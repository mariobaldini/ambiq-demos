"""Trains the doodle network on graphics cards and writes its weights for `doodle quantize`.

The pictures come from `doodle pictures`, so the network learns from the bytes that the board draws.

    python3 -I train.py --tool <doodle> --data <folder> --out <model.f32>

`--start <model.f32>` goes on from a trained model, also one with other names: each name takes its scores from the file
`<model.f32>.names` that this program writes beside every model.
"""

import sys

sys.dont_write_bytecode = True

import argparse
import math
import queue
import struct
import subprocess
import threading
import time

import numpy
import torch
from torch import nn
from torch.nn import functional

HEADER = struct.Struct("<8sIIIQ")
SHARES = (0.999, 0.9999, 0.99999, 1.0)
BINS = 4096


class Pictures:
    """The records of one `doodle pictures` run."""

    def __init__(self, tool, data, part, extra=()):
        command = [tool, "pictures", "--data", data, "--part", part, *extra]
        self.process = subprocess.Popen(command, stdout=subprocess.PIPE, bufsize=0)
        magic, self.side, self.parts, self.classes, self.records = HEADER.unpack(self.exactly(HEADER.size))
        if magic != b"DOODLE02":
            raise SystemExit(f"{tool}: not a picture stream. Build the tool from this source tree and run again")
        self.record = 4 + self.parts * self.side * self.side

    def exactly(self, count):
        parts = bytearray(count)
        view = memoryview(parts)
        done = 0
        while done < count:
            got = self.process.stdout.readinto(view[done:])
            if not got:
                raise SystemExit("doodle pictures: the stream ended early. Read its message above")
            done += got
        return parts

    def batches(self, size, count):
        """Yields (pictures, classes, recognized) of `count` records, read ahead by one thread."""
        ready = queue.Queue(maxsize=6)

        def read():
            left = count
            while left:
                take = min(size, left)
                block = numpy.frombuffer(self.exactly(take * self.record), dtype=numpy.uint8).reshape(take, self.record)
                ready.put(torch.from_numpy(block))
                left -= take
            ready.put(None)

        threading.Thread(target=read, daemon=True).start()
        while (block := ready.get()) is not None:
            yield split(block.cuda(non_blocking=True), self.side)

    def everything(self):
        block = numpy.frombuffer(self.exactly(self.records * self.record), dtype=numpy.uint8).reshape(self.records, self.record)
        self.process.wait()
        return torch.from_numpy(block.copy())


def split(block, side):
    classes = block[:, 0].long() | (block[:, 1].long() << 8)
    return block[:, 4:].reshape(len(block), -1, side, side), classes, block[:, 2] != 0


class Unit(nn.Module):
    """One 3 x 3 convolution of the board: its sum, the kept input where the layer adds one, then the cut at zero."""

    def __init__(self, inputs, outputs, stride, add):
        super().__init__()
        self.conv = nn.Conv2d(inputs, outputs, 3, stride, 1, bias=False)
        self.norm = nn.BatchNorm2d(outputs)
        self.stride = stride
        self.add = add
        self.limit = None
        if add:
            nn.init.zeros_(self.norm.weight)

    def forward(self, values, kept=None):
        values = self.norm(self.conv(values))
        if self.add:
            values = values + kept
        values = functional.relu(values)
        if self.limit is not None:
            values = self.limit.observe(values)
        return values


class Network(nn.Module):
    """`c<n>` is a convolution, `d<n>` one that halves the side, `r<count>` blocks of two with the input added, `f<n>` the scores."""

    def __init__(self, layers, classes, parts):
        super().__init__()
        units = []
        self.keeps = []
        channels = parts
        for word in layers.split():
            kind, number = word[0], int(word[1:])
            if kind in "cd":
                units.append(Unit(channels, number, 2 if kind == "d" else 1, False))
                self.keeps.append(False)
                channels = number
            elif kind == "r":
                for _ in range(number):
                    units += [Unit(channels, channels, 1, False), Unit(channels, channels, 1, True)]
                    self.keeps += [True, False]
            elif kind == "f":
                if number != classes:
                    raise SystemExit(f"--layers ends with f{number}, and the pictures have {classes} objects. End it with f{classes}")
            else:
                raise SystemExit(f"--layers: unknown word {word}. Use c<n>, d<n>, r<count> and f<n>")
        self.units = nn.ModuleList(units)
        self.scores = nn.Linear(channels, classes)

    def forward(self, pictures):
        values = pictures.float() / 255
        kept = None
        for unit, keep in zip(self.units, self.keeps):
            if keep:
                kept = values
            values = unit(values, kept)
        return self.scores(values.mean((2, 3)))

    def products(self, side):
        total = 0
        for unit in self.units:
            side //= unit.stride
            total += side * side * 9 * unit.conv.in_channels * unit.conv.out_channels
        return total + self.scores.in_features * self.scores.out_features

    def weights(self):
        return sum(unit.conv.weight.numel() for unit in self.units) + self.scores.weight.numel()


class Limit:
    """Counts the values of one layer in steps up to its largest value, so a share of the values gives a limit."""

    def __init__(self):
        self.largest = 0.0
        self.counts = None

    def observe(self, values):
        if self.counts is None:
            self.largest = max(self.largest, float(values.max()))
        else:
            self.counts += torch.histc(values.float().flatten(), BINS, 0, self.largest)
        return values

    def at(self, share):
        if share >= 1:
            return self.largest
        # Zeros are most of the values, and they say nothing about the range.
        counts = self.counts.clone()
        counts[0] = 0
        reached = torch.cumsum(counts, 0) / counts.sum()
        return self.largest * (int(torch.searchsorted(reached, share)) + 1) / BINS


def score(model, block, side, size=2048):
    """First guesses and top threes that are right, for all drawings and for those that the game recognized."""
    model.eval()
    right = torch.zeros(4, dtype=torch.long, device="cuda")
    with torch.no_grad(), torch.autocast("cuda", dtype=torch.float16):
        for start in range(0, len(block), size):
            pictures, classes, recognized = split(block[start : start + size].cuda(), side)
            best = model(pictures).topk(3, 1).indices
            first = best[:, 0] == classes
            third = (best == classes[:, None]).any(1)
            right += torch.stack([first.sum(), third.sum(), (first & recognized).sum(), (third & recognized).sum()])
    return right.tolist(), int((block[:, 2] != 0).sum())


def report(name, counts, recognized, total):
    return (
        f"{name}: first guess {100 * counts[0] / total:.2f}%, top three {100 * counts[1] / total:.2f}%"
        f" (recognized by the game: {100 * counts[2] / recognized:.2f}%, {100 * counts[3] / recognized:.2f}%)"
    )


def export(model, check, side, path):
    """Writes each layer with its normalization folded in, and the limits of its values for each share."""
    model.eval()
    limits = [Limit() for _ in model.units]
    for unit, limit in zip(model.units, limits):
        unit.limit = limit
    with torch.no_grad():
        for counting in (False, True):
            for limit in limits:
                if counting:
                    limit.counts = torch.zeros(BINS, device="cuda")
            for start in range(0, min(len(check), 20000), 1000):
                model(split(check[start : start + 1000].cuda(), side)[0])
    with torch.no_grad(), open(path, "wb") as file:
        file.write(struct.pack("<8sII", b"DOODLEF1", len(model.units) + 1, len(SHARES)))
        file.write(numpy.asarray(SHARES, dtype="<f4").tobytes())
        for unit, keep, limit in zip(model.units, model.keeps, limits):
            norm = unit.norm
            gain = norm.weight / torch.sqrt(norm.running_var + norm.eps)
            kernel = (unit.conv.weight * gain[:, None, None, None]).permute(0, 2, 3, 1)
            bias = norm.bias - norm.running_mean * gain
            file.write(struct.pack("<6I", 0, unit.conv.in_channels, unit.conv.out_channels, unit.stride, int(unit.add), int(keep)))
            file.write(kernel.contiguous().cpu().numpy().astype("<f4").tobytes())
            file.write(bias.cpu().numpy().astype("<f4").tobytes())
            file.write(numpy.asarray([limit.at(share) for share in SHARES], dtype="<f4").tobytes())
            unit.limit = None
        file.write(struct.pack("<6I", 1, model.scores.in_features, model.scores.out_features, 1, 0, 0))
        file.write(model.scores.weight.cpu().numpy().astype("<f4").tobytes())
        file.write(model.scores.bias.cpu().numpy().astype("<f4").tobytes())
        file.write(numpy.zeros(len(SHARES), dtype="<f4").tobytes())


def names_of(tool):
    """The names of the network of `tool`, in the order of its classes."""
    listed = subprocess.run([tool, "names"], capture_output=True, text=True)
    if listed.returncode != 0:
        raise SystemExit(f"{tool}: it does not print its names. Build the tool from this source tree and run again")
    return [name for name in listed.stdout.split("\n") if name]


def take(model, path, names):
    """Fills `model` with the layers of a stored model. A name that the stored model does not know keeps its random scores.

    The stored layers hold their normalization already, so each normalization of `model` starts as one that changes nothing.
    """
    with open(path, "rb") as file:
        data = file.read()
    try:
        with open(path + ".names") as file:
            rows = {name: row for row, name in enumerate(name for name in file.read().split("\n") if name)}
    except OSError:
        raise SystemExit(f"{path}.names: missing. Write the names of that model into it, one on each line, in the order of its classes")
    magic, layers, shares = struct.unpack_from("<8sII", data, 0)
    if magic != b"DOODLEF1" or layers != len(model.units) + 1:
        raise SystemExit(f"{path}: not a model of these layers. Give the --layers that trained it")
    at = 16 + 4 * shares
    with torch.no_grad():
        for unit, keep in zip(model.units, model.keeps):
            if struct.unpack_from("<6I", data, at) != (0, unit.conv.in_channels, unit.conv.out_channels, unit.stride, int(unit.add), int(keep)):
                raise SystemExit(f"{path}: not a model of these layers. Give the --layers that trained it")
            at += 24
            inputs, outputs = unit.conv.in_channels, unit.conv.out_channels
            kernel = numpy.frombuffer(data, "<f4", outputs * 9 * inputs, at).reshape(outputs, 3, 3, inputs)
            at += kernel.nbytes
            bias = numpy.frombuffer(data, "<f4", outputs, at)
            at += 4 * outputs + 4 * shares
            unit.conv.weight.copy_(torch.from_numpy(kernel.copy()).permute(0, 3, 1, 2))
            unit.norm.weight.fill_(1)
            unit.norm.bias.copy_(torch.from_numpy(bias.copy()))
            unit.norm.running_mean.zero_()
            unit.norm.running_var.fill_(1 - unit.norm.eps)
        _, inputs, outputs = struct.unpack_from("<3I", data, at)
        if inputs != model.scores.in_features or outputs != len(rows):
            raise SystemExit(f"{path}: its scores do not fit {path}.names or these layers. Give the --layers that trained it")
        at += 24
        weight = numpy.frombuffer(data, "<f4", outputs * inputs, at).reshape(outputs, inputs)
        bias = numpy.frombuffer(data, "<f4", outputs, at + weight.nbytes)
        known = 0
        for row, name in enumerate(names):
            if name in rows:
                model.scores.weight[row].copy_(torch.from_numpy(weight[rows[name]].copy()))
                model.scores.bias[row] = float(bias[rows[name]])
                known += 1
    return known


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tool", required=True, help="the doodle program of this source tree")
    parser.add_argument("--data", required=True, help="the folder of the Quick, Draw! files")
    parser.add_argument("--out", required=True, help="the file of the trained weights")
    parser.add_argument("--layers", required=True, help="the layers, as in engine/model.zig")
    parser.add_argument("--each", type=int, default=20000, help="learning drawings of each object")
    parser.add_argument("--epochs", type=int, default=10, help="passes over the learning drawings")
    parser.add_argument("--batch", type=int, default=512, help="drawings of one learning step")
    parser.add_argument("--rate", type=float, default=0.4, help="highest learning rate")
    parser.add_argument("--decay", type=float, default=5e-5, help="pull of the weights toward zero")
    parser.add_argument("--smoothing", type=float, default=0.1, help="share of the target that all objects divide")
    parser.add_argument("--turn", type=float, default=0.17, help="largest turn of a learning drawing in radians")
    parser.add_argument("--stretch", type=float, default=0.12, help="largest stretch of a learning drawing, as a logarithm")
    parser.add_argument("--shake", type=float, default=0, help="how far a finger misses its way, as a share of the longer side")
    parser.add_argument("--quick", type=float, default=0, help="most that a quick hand leaves out of a learning drawing, from 0 to 1")
    parser.add_argument("--seed", type=int, default=1, help="start of every random choice")
    parser.add_argument("--threads", type=int, default=0, help="worker threads of the picture tool, 0 for one per processor")
    parser.add_argument("--average", type=float, default=0.9998, help="share of the old weights in the running average")
    parser.add_argument("--recognized", action="store_true", help="learn only from drawings that the game recognized")
    parser.add_argument("--parts", type=int, default=1, help="3 learns from pictures in three parts by the order of drawing")
    parser.add_argument("--start", default="", help="a trained model to go on from, with its .names file beside it")
    options = parser.parse_args()

    torch.manual_seed(options.seed)
    torch.backends.cudnn.benchmark = True
    common = ["--threads", str(options.threads), "--parts", str(options.parts)]
    checking = Pictures(options.tool, options.data, "check", common)
    side, classes = checking.side, checking.classes
    check = checking.everything()
    learn_options = ["--each", str(options.each), "--epochs", str(options.epochs), "--seed", str(options.seed)]
    learn_options += ["--turn", str(options.turn), "--stretch", str(options.stretch), "--shake", str(options.shake), "--quick", str(options.quick)]
    if not options.recognized:
        learn_options.append("--unrecognized")
    learning = Pictures(options.tool, options.data, "learn", common + learn_options)
    each_pass = learning.records // options.epochs
    steps = math.ceil(each_pass / options.batch) * options.epochs

    names = names_of(options.tool)
    if len(names) != classes:
        raise SystemExit(f"{options.tool}: it prints {len(names)} names for {classes} objects. Build the tool from this source tree and run again")
    model = Network(options.layers, classes, checking.parts).cuda().to(memory_format=torch.channels_last)
    average = Network(options.layers, classes, checking.parts).cuda().to(memory_format=torch.channels_last)
    if options.start:
        known = take(model, options.start, names)
        counts, recognized = score(model, check, side)
        print(f"{options.start}: {known} of {classes} names are known. " + report("start", counts, recognized, len(check)), flush=True)
    average.load_state_dict(model.state_dict())
    print(f"{len(model.units)} convolutions, {model.weights()} weights, {model.products(side)} products for one drawing", flush=True)
    print(f"{each_pass} learning drawings in each of {options.epochs} passes, {len(check)} checking drawings", flush=True)

    plain = [value for name, value in model.named_parameters() if value.ndim <= 1]
    kernels = [value for name, value in model.named_parameters() if value.ndim > 1]
    groups = [{"params": kernels, "weight_decay": options.decay}, {"params": plain, "weight_decay": 0}]
    optimizer = torch.optim.SGD(groups, lr=options.rate, momentum=0.9, nesterov=True)
    warm = max(1, steps // 50)
    schedule = torch.optim.lr_scheduler.LambdaLR(
        optimizer, lambda step: (step + 1) / warm if step < warm else 0.5 * (1 + math.cos(math.pi * (step - warm) / (steps - warm)))
    )
    scaler = torch.amp.GradScaler("cuda")

    step = 0
    for epoch in range(options.epochs):
        model.train()
        if options.start:
            # The taken layers work with the normalization that they hold, and the numbers of a batch would replace it.
            for unit in model.units:
                unit.norm.eval()
        started = time.time()
        loss_sum, seen = 0.0, 0
        for pictures, wanted, _ in learning.batches(options.batch, each_pass):
            pictures = pictures.contiguous(memory_format=torch.channels_last)
            with torch.autocast("cuda", dtype=torch.float16):
                loss = functional.cross_entropy(model(pictures), wanted, label_smoothing=options.smoothing)
            optimizer.zero_grad(set_to_none=True)
            scaler.scale(loss).backward()
            scaler.step(optimizer)
            scaler.update()
            schedule.step()
            step += 1
            # The first steps move far, so the average follows them closely.
            keep = min(options.average, (1 + step) / (10 + step))
            with torch.no_grad():
                for old, new in zip(average.parameters(), model.parameters()):
                    old.lerp_(new, 1 - keep)
                for old, new in zip(average.buffers(), model.buffers()):
                    if old.dtype.is_floating_point:
                        old.lerp_(new, 1 - keep)
                    else:
                        old.copy_(new)
            if step % 100 == 0:
                loss_sum += float(loss.detach()) * len(wanted)
                seen += len(wanted)
        counts, recognized = score(average, check, side)
        rate = each_pass / (time.time() - started)
        print(f"pass {epoch + 1}: loss {loss_sum / max(seen, 1):.4f}, {rate:.0f} drawings a second, " + report("checking", counts, recognized, len(check)), flush=True)

    export(average, check, side, options.out)
    with open(options.out + ".names", "w") as file:
        file.write("".join(name + "\n" for name in names))
    print(f"{options.out}: written", flush=True)


if __name__ == "__main__":
    main()
