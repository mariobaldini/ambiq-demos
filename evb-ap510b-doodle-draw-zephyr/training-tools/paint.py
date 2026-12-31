"""Trains a small network that paints one picture, checks it with the integer arithmetic of the board, and packs
the networks into one file for the board.

The network maps the position of a pixel to one score for each colour of a small palette. The pixel is the palette
mixed with the softmax of the scores. The scores are computed on a coarse grid and enlarged before the softmax.

    python3 -I paint.py --target <picture.ppm> --palette-from <larger.ppm> --background 17212e \
        --hidden 24,24 --freqs 5 --colors 8 --factor 2 --out <network.npz> --preview <preview.png>
    python3 -I paint.py --pack <pictures.bin> --list <list.tsv>
    python3 -I paint.py --check <pictures.bin>

The target is a binary PPM (P6) at the shown size, on its final background. `--palette-from` is the same picture
rendered larger, so that thin parts keep their colour in the palette. Each line of the list is a label, a tab and
its `.npz`, in the order of the directory. Every reported number comes from `render`, which uses only 64-bit
integers.

Integer inference (`>>` is an arithmetic shift, `//` rounds down, `rq(v, M, s) = (v * M + (1 << (s - 1))) >> s`):

    grid:      W nodes across, D = W - 1, node i sits at shown pixel i * factor; the same for the rows
    features:  SIN[m] = clamp(floor(128.5 + 127 * sin(pi * m / D)), 1, 255) for m = 0 .. 2D-1, COS alike
               feature(k, i) = SIN[(i << k) mod 2D] and COS[(i << k) mod 2D], k = 0 .. freqs-1, zero point 128
               order: sin x, cos x, sin y, cos y
    dense:     acc = bias + sum(w * (a - zero_point)); the zero point is 128 for the features and 0 afterwards
    hidden:    a = clamp(rq(acc, M, s), 0, 255)
    scores:    S = clamp(rq(acc, M, s), -32768, 32767), one unit is 1/16 nat
    enlarge:   shown pixel (x, y) = (i * f + rx, j * f + ry), f = factor
               U = (f-ry)*(f-rx)*S[j][i] + (f-ry)*rx*S[j][i+1] + ry*(f-rx)*S[j+1][i] + ry*rx*S[j+1][i+1]
    softmax:   d = max(U) - U; e = LUT[d] for d < 144*f*f, else 0; LUT[d] = floor(4096 * exp(-d / (16*f*f)) + 0.5)
    colour:    E = sum(e); channel = (sum(e * palette) + E // 2) // E

The `.npz` holds: `shown` (height, width), `factor`, `freqs`, `sin_x`, `cos_x`, `sin_y`, `cos_y` (u8 tables of 2D
entries), `palette` (u8, colours x 3), `lut` (u16), and for each layer n from 0: `w<n>` (i8, outputs x inputs),
`b<n>` (i32), `m<n>` (i32 multiplier), `s<n>` (u8 shift).

The pack file, all little endian, every offset from the start of the file and a multiple of 4:

    0    "DOODLEP1", u16 pictures, u16 tables, u16 luts, u16 zero
    16   directory, 40 bytes for each picture: name (24 bytes, zero padded), u32 offset and u32 size of its record,
         u32 CRC-32 of the rendered picture (height x width x 3 bytes r, g, b, row by row), u32 zero
    then for each table: u16 D, u16 zero, u32 offset; at the offset 2D bytes SIN, then 2D bytes COS
    then for each lut: u16 factor, u16 count (144 * f * f), u32 offset; at the offset count u16 values
    record:  u16 width, u16 height, u8 factor, u8 freqs, u8 colours, u8 layers, u16 x table, u16 y table, u16 lut,
             u16 zero, then colours x 3 bytes r, g, b, zero padded to a multiple of 4, then the layers
    layer:   u16 inputs, u16 outputs, outputs x i32 bias, outputs x i32 multiplier, outputs x u8 shift (padded
             to a multiple of 4), outputs x inputs i8 weights, one row for each output (padded to a multiple of 4)
"""

import sys

sys.dont_write_bytecode = True

import argparse
import json
import math
import struct
import time
import zlib

import numpy
import torch
from torch.nn import functional

SCORE_UNITS = 16
LUT_ONE = 4096
LUT_NATS = 9
PALETTE_NEED = 3.0
MAGIC = b"DOODLEP1"
HEADER = struct.Struct("<8sHHHH")
ENTRY = struct.Struct("<24sIIII")
TABLE = struct.Struct("<HHI")
RECORD = struct.Struct("<HHBBBBHHHH")
LAYER = struct.Struct("<HH")


def read_ppm(path):
    data = open(path, "rb").read()
    fields = []
    at = 0
    while len(fields) < 4:
        while data[at : at + 1].isspace():
            at += 1
        if data[at : at + 1] == b"#":
            at = data.index(b"\n", at) + 1
            continue
        end = at
        while not data[end : end + 1].isspace():
            end += 1
        fields.append(data[at:end])
        at = end
    if fields[0] != b"P6" or fields[3] != b"255":
        raise SystemExit(f"{path}: not an 8-bit binary PPM; convert it with `magick <in> -depth 8 <out>.ppm`")
    width, height = int(fields[1]), int(fields[2])
    return numpy.frombuffer(data, numpy.uint8, width * height * 3, at + 1).reshape(height, width, 3).copy()


def write_png(path, pixels):
    height, width, _ = pixels.shape
    rows = numpy.concatenate([numpy.zeros((height, 1), numpy.uint8), pixels.reshape(height, width * 3)], axis=1)

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    with open(path, "wb") as out:
        out.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows.tobytes(), 9)))
        out.write(chunk(b"IEND", b""))


def palette_of(source, count, background):
    """The background first, then the flat colours that explain the most pixels, as many as the picture needs."""
    image = source.astype(numpy.int64)
    flat = numpy.ones(image.shape[:2], bool)
    for axis in (0, 1):
        for shift in (1, -1):
            flat &= numpy.abs(image - numpy.roll(image, shift, axis)).max(axis=2) <= 4
    pixels = image[flat] if flat.sum() >= 64 else image.reshape(-1, 3)
    packed = (pixels[:, 0] << 16) | (pixels[:, 1] << 8) | pixels[:, 2]
    values, counts = numpy.unique(packed, return_counts=True)
    colours = numpy.stack([values >> 16, (values >> 8) & 255, values & 255], axis=1).astype(numpy.float64)
    weights = counts.astype(numpy.float64)
    centres = [numpy.array(background, numpy.float64)]
    while len(centres) < count:
        distance = numpy.min([((colours - c) ** 2).sum(axis=1) for c in centres], axis=0)
        gain = distance * weights
        if gain.max() < PALETTE_NEED * weights.sum():
            break
        centres.append(colours[gain.argmax()].copy())
    centres = numpy.array(centres)
    for _ in range(30):
        owner = ((colours[:, None, :] - centres[None, :, :]) ** 2).sum(axis=2).argmin(axis=1)
        for index in range(1, len(centres)):
            mine = owner == index
            if mine.any():
                centres[index] = (colours[mine] * weights[mine, None]).sum(axis=0) / weights[mine].sum()
    owner = ((colours[:, None, :] - centres[None, :, :]) ** 2).sum(axis=2).argmin(axis=1)
    for index in range(1, len(centres)):
        mine = numpy.flatnonzero(owner == index)
        if len(mine):
            centres[index] = colours[mine[weights[mine].argmax()]]
    return numpy.clip(numpy.round(centres), 0, 255).astype(numpy.uint8)


def labels_of(target, palette):
    """Each pixel as the mix of the two palette colours that explains it best."""
    pixels = target.reshape(-1, 3).astype(numpy.float64)
    colours = palette.astype(numpy.float64)
    best = numpy.full(len(pixels), numpy.inf)
    labels = numpy.zeros((len(pixels), len(colours)))
    labels[:, 0] = 1.0
    for first in range(len(colours)):
        for second in range(first + 1, len(colours)):
            along = colours[second] - colours[first]
            length = along @ along
            if length == 0:
                continue
            share = numpy.clip((pixels - colours[first]) @ along / length, 0.0, 1.0)
            error = ((pixels - colours[first] - share[:, None] * along) ** 2).sum(axis=1)
            better = error < best
            best[better] = error[better]
            labels[better] = 0.0
            labels[better, first] = 1.0 - share[better]
            labels[better, second] = share[better]
    return labels.reshape(target.shape[0], target.shape[1], -1)


def axis_tables(nodes):
    span = nodes - 1
    angle = numpy.pi * numpy.arange(2 * span, dtype=numpy.float64) / span
    sine = numpy.clip(numpy.floor(128.5 + 127.0 * numpy.sin(angle)), 1, 255).astype(numpy.uint8)
    cosine = numpy.clip(numpy.floor(128.5 + 127.0 * numpy.cos(angle)), 1, 255).astype(numpy.uint8)
    return sine, cosine


def lut_of(factor):
    units = SCORE_UNITS * factor * factor
    return numpy.floor(LUT_ONE * numpy.exp(-numpy.arange(LUT_NATS * units) / units) + 0.5).astype(numpy.uint16)


def axis_features(sine, cosine, freqs):
    span = len(sine) // 2
    nodes = numpy.arange(span + 1, dtype=numpy.int64)
    columns = [sine[(nodes << k) % (2 * span)] for k in range(freqs)]
    columns += [cosine[(nodes << k) % (2 * span)] for k in range(freqs)]
    return numpy.stack(columns, axis=1).astype(numpy.int64) - 128


def grid_inputs(net):
    across = axis_features(net["sin_x"], net["cos_x"], int(net["freqs"]))
    down = axis_features(net["sin_y"], net["cos_y"], int(net["freqs"]))
    rows, columns = len(down), len(across)
    wide = numpy.broadcast_to(across[None, :, :], (rows, columns, across.shape[1]))
    tall = numpy.broadcast_to(down[:, None, :], (rows, columns, down.shape[1]))
    return numpy.concatenate([wide, tall], axis=2).reshape(rows * columns, -1)


def requantize(acc, multiplier, shift):
    shift = shift.astype(numpy.int64)
    return (acc * multiplier.astype(numpy.int64) + (numpy.int64(1) << (shift - 1))) >> shift


def multiplier_of(ratio):
    shift = numpy.clip(30 - numpy.floor(numpy.log2(ratio)), 1, 62).astype(numpy.int64)
    multiplier = numpy.floor(ratio * (2.0**shift) + 0.5).astype(numpy.int64)
    over = multiplier >= 2**31
    multiplier[over] >>= 1
    shift[over] -= 1
    return multiplier.astype(numpy.int32), shift.astype(numpy.uint8)


def layers_of(net):
    return sum(1 for key in net if key[0] == "w" and key[1:].isdigit())


def render(net):
    """The picture at the shown size, from 64-bit integers only."""
    layers = layers_of(net)
    value = grid_inputs(net)
    for index in range(layers):
        acc = value @ net[f"w{index}"].astype(numpy.int64).T + net[f"b{index}"].astype(numpy.int64)
        scaled = requantize(acc, net[f"m{index}"], net[f"s{index}"])
        value = numpy.clip(scaled, 0, 255) if index + 1 < layers else numpy.clip(scaled, -32768, 32767)
    rows, columns = len(net["sin_y"]) // 2 + 1, len(net["sin_x"]) // 2 + 1
    height, width = (int(n) for n in net["shown"])
    factor = int(net["factor"])
    scores = value.reshape(rows, columns, -1)
    if factor > 1:
        full = numpy.zeros((factor * (rows - 1), factor * (columns - 1), scores.shape[2]), numpy.int64)
        for ry in range(factor):
            for rx in range(factor):
                full[ry::factor, rx::factor] = (
                    (factor - ry) * (factor - rx) * scores[:-1, :-1]
                    + (factor - ry) * rx * scores[:-1, 1:]
                    + ry * (factor - rx) * scores[1:, :-1]
                    + ry * rx * scores[1:, 1:]
                )
        scores = full
    scores = scores[:height, :width]
    lut = numpy.concatenate([net["lut"].astype(numpy.int64), numpy.zeros(1, numpy.int64)])
    distance = scores.max(axis=2, keepdims=True) - scores
    share = lut[numpy.minimum(distance, len(lut) - 1)]
    total = share.sum(axis=2, keepdims=True)
    mixed = (share @ net["palette"].reshape(-1, 3).astype(numpy.int64) + total // 2) // total
    return mixed.astype(numpy.uint8)


def round_through(value):
    return value + (torch.floor(value + 0.5) - value).detach()


class Painter(torch.nn.Module):
    def __init__(self, inputs, hidden, colours):
        super().__init__()
        sizes = [inputs] + hidden + [colours]
        self.weights = torch.nn.ParameterList()
        self.biases = torch.nn.ParameterList()
        for fan_in, fan_out in zip(sizes[:-1], sizes[1:]):
            bound = 1.0 / math.sqrt(fan_in)
            self.weights.append(torch.nn.Parameter(torch.empty(fan_out, fan_in).uniform_(-bound, bound)))
            self.biases.append(torch.nn.Parameter(torch.empty(fan_out).uniform_(-bound, bound)))
        self.log_steps = torch.nn.Parameter(torch.zeros(len(hidden)))
        self.quantized = False

    def layer(self, index, value, step_in):
        weight, bias = self.weights[index], self.biases[index]
        if self.quantized:
            scale = weight.detach().abs().amax(dim=1, keepdim=True).clamp_min(1e-9) / 127.0
            weight = round_through(weight / scale) * scale
            unit = scale[:, 0] * step_in
            bias = round_through(bias / unit) * unit
        return value @ weight.T + bias

    def forward(self, value, keep=None):
        step_in = 1.0 / 127.0
        for index in range(len(self.weights) - 1):
            value = self.layer(index, value, step_in)
            if self.quantized:
                step_in = torch.exp(self.log_steps[index])
                value = round_through(torch.clamp(value / step_in, 0.0, 255.0)) * step_in
            else:
                value = torch.relu(value)
                if keep is not None:
                    keep.append(value)
        value = self.layer(len(self.weights) - 1, value, step_in)
        if self.quantized:
            value = round_through(value * SCORE_UNITS) / SCORE_UNITS
        return value

    def calibrate(self, inputs):
        kept = []
        with torch.no_grad():
            self.forward(inputs, kept)
            for index, value in enumerate(kept):
                top = torch.quantile(value.flatten()[:: max(1, value.numel() // 1_000_000)], 0.9995)
                self.log_steps[index] = torch.log(top.clamp_min(1e-6) / 255.0)
        self.quantized = True

    def integers(self):
        net = {}
        step_in = 1.0 / 127.0
        with torch.no_grad():
            for index, (weight, bias) in enumerate(zip(self.weights, self.biases)):
                weight, bias = weight.double().cpu().numpy(), bias.double().cpu().numpy()
                scale = numpy.maximum(numpy.abs(weight).max(axis=1), 1e-9) / 127.0
                last = index + 1 == len(self.weights)
                step_out = 1.0 / SCORE_UNITS if last else float(torch.exp(self.log_steps[index].double()))
                unit = scale * step_in
                net[f"w{index}"] = numpy.clip(numpy.floor(weight / scale[:, None] + 0.5), -127, 127).astype(numpy.int8)
                net[f"b{index}"] = numpy.clip(numpy.floor(bias / unit + 0.5), -(2**31), 2**31 - 1).astype(numpy.int32)
                net[f"m{index}"], net[f"s{index}"] = multiplier_of(unit / step_out)
                step_in = step_out
        return net


def train(args, target, palette, base):
    device = torch.device(args.device if args.device != "auto" else "cuda" if torch.cuda.is_available() else "cpu")
    if args.threads:
        torch.set_num_threads(args.threads)
    torch.manual_seed(args.seed)
    height, width, _ = target.shape
    rows, columns = len(base["sin_y"]) // 2 + 1, len(base["sin_x"]) // 2 + 1
    factor = args.factor
    inputs = torch.tensor(grid_inputs(base), dtype=torch.float32, device=device) / 127.0
    wanted = torch.tensor(target, dtype=torch.float32, device=device) / 255.0
    colours = torch.tensor(palette, dtype=torch.float32, device=device) / 255.0
    labels = torch.tensor(labels_of(target, palette), dtype=torch.float32, device=device)
    model = Painter(inputs.shape[1], args.hidden, len(palette)).to(device)
    float_steps = int(args.steps * args.float_share)

    def picture():
        scores = model(inputs).reshape(1, rows, columns, -1).permute(0, 3, 1, 2)
        if factor > 1:
            size = (factor * (rows - 1) + 1, factor * (columns - 1) + 1)
            scores = functional.interpolate(scores, size=size, mode="bilinear", align_corners=True)
        return scores[0, :, :height, :width].permute(1, 2, 0)

    # The colour error alone stalls when a palette colour loses everywhere early: its softmax share and its
    # gradient both vanish. The label term keeps every colour alive.
    def phase(steps, rate_from, rate_to, label_from, label_to):
        optimizer = torch.optim.Adam(model.parameters(), lr=rate_from)
        for step in range(steps):
            rate = rate_to + (rate_from - rate_to) * 0.5 * (1.0 + math.cos(math.pi * step / steps))
            for group in optimizer.param_groups:
                group["lr"] = rate
            scores = picture()
            loss = functional.mse_loss(torch.softmax(scores, dim=2) @ colours, wanted)
            label_weight = label_from + (label_to - label_from) * step / steps
            total = loss
            if label_weight > 0:
                total = loss - label_weight * (labels * torch.log_softmax(scores, dim=2)).sum(dim=2).mean()
            optimizer.zero_grad(set_to_none=True)
            total.backward()
            optimizer.step()
            if args.trace and step % args.trace == 0:
                print(f"step {step} rate {rate:.2e} psnr {-10.0 * math.log10(loss.item()):.2f}", file=sys.stderr)
        return loss.item() if steps else float("nan")

    float_loss = phase(float_steps, args.rate, args.rate * 0.1, args.label_weight, args.label_weight)
    model.calibrate(inputs)
    quantized_loss = phase(args.steps - float_steps, args.rate * 0.3, args.rate * 0.003, args.label_weight, 0.0)
    return model.integers(), float_loss, quantized_loss


def psnr(a, b):
    error = ((a.astype(numpy.float64) - b.astype(numpy.float64)) ** 2).mean()
    return 99.0 if error == 0 else 10.0 * math.log10(255.0**2 / error)


def padded(data):
    return data + bytes(-len(data) % 4)


def record_of(net, x_table, y_table, lut):
    height, width = (int(n) for n in net["shown"])
    palette = net["palette"].reshape(-1, 3).astype(numpy.uint8)
    layers = layers_of(net)
    parts = [
        RECORD.pack(width, height, int(net["factor"]), int(net["freqs"]), len(palette), layers, x_table, y_table, lut, 0),
        padded(palette.tobytes()),
    ]
    for index in range(layers):
        weight = net[f"w{index}"]
        parts.append(LAYER.pack(weight.shape[1], weight.shape[0]))
        parts.append(net[f"b{index}"].astype("<i4").tobytes())
        parts.append(net[f"m{index}"].astype("<i4").tobytes())
        parts.append(padded(net[f"s{index}"].astype(numpy.uint8).tobytes()))
        parts.append(padded(weight.astype(numpy.int8).tobytes()))
    return b"".join(parts)


def pack(path, entries):
    spans, factors, records = [], [], []
    for label, source, net in entries:
        if len(label.encode()) > 24:
            raise SystemExit(f"{source}: the label `{label}` is longer than the 24 bytes of a directory name")
        if "codes" in net or ("raw" in net and int(net["raw"])) or net["w0"].shape[1] != 4 * int(net["freqs"]):
            raise SystemExit(f"{source}: the pack holds only plain networks; train it again with this paint.py")
        indexes = []
        for axis in ("x", "y"):
            span = len(net[f"sin_{axis}"]) // 2
            sine, cosine = axis_tables(span + 1)
            if not (numpy.array_equal(sine, net[f"sin_{axis}"]) and numpy.array_equal(cosine, net[f"cos_{axis}"])):
                raise SystemExit(f"{source}: its {axis} table differs from the table of D = {span}; train it again")
            if span not in spans:
                spans.append(span)
            indexes.append(spans.index(span))
        factor = int(net["factor"])
        if not numpy.array_equal(lut_of(factor), net["lut"]):
            raise SystemExit(f"{source}: its softmax table differs from the table of factor {factor}; train it again")
        if factor not in factors:
            factors.append(factor)
        record = record_of(net, indexes[0], indexes[1], factors.index(factor))
        records.append((label, record, zlib.crc32(render(net).tobytes())))
    at = HEADER.size + ENTRY.size * len(records) + TABLE.size * (len(spans) + len(factors))
    tables, luts, directory, blobs = [], [], [], []
    for span in spans:
        sine, cosine = axis_tables(span + 1)
        tables.append(TABLE.pack(span, 0, at))
        blobs.append(sine.tobytes() + cosine.tobytes())
        at += len(blobs[-1])
    for factor in factors:
        values = lut_of(factor)
        luts.append(TABLE.pack(factor, len(values), at))
        blobs.append(values.astype("<u2").tobytes())
        at += len(blobs[-1])
    for label, record, crc in records:
        directory.append(ENTRY.pack(label.encode(), at, len(record), crc, 0))
        blobs.append(record)
        at += len(record)
    with open(path, "wb") as out:
        out.write(HEADER.pack(MAGIC, len(records), len(spans), len(factors), 0))
        out.write(b"".join(directory + tables + luts + blobs))
    return at


def unpack(data):
    """The pictures of a pack file as (name, crc, network), from its bytes alone."""
    magic, pictures, table_count, lut_count, zero = HEADER.unpack_from(data, 0)
    if magic != MAGIC or zero:
        raise SystemExit("paint.py: not a pack file: it does not start with DOODLEP1; write it with --pack")
    at = HEADER.size + ENTRY.size * pictures
    tables, luts = [], []
    for index in range(table_count):
        span, zero, offset = TABLE.unpack_from(data, at + TABLE.size * index)
        if zero or offset % 4:
            raise SystemExit(f"paint.py: table {index} of the pack file is damaged; write the file again with --pack")
        sine = numpy.frombuffer(data, numpy.uint8, 2 * span, offset)
        tables.append((sine, numpy.frombuffer(data, numpy.uint8, 2 * span, offset + 2 * span)))
    at += TABLE.size * table_count
    for index in range(lut_count):
        factor, count, offset = TABLE.unpack_from(data, at + TABLE.size * index)
        if count != 144 * factor * factor or offset % 4:
            raise SystemExit(f"paint.py: lut {index} of the pack file is damaged; write the file again with --pack")
        luts.append((factor, numpy.frombuffer(data, "<u2", count, offset)))
    found = []
    for index in range(pictures):
        name, offset, size, crc, zero = ENTRY.unpack_from(data, HEADER.size + ENTRY.size * index)
        name = name.rstrip(b"\0").decode()
        width, height, factor, freqs, colours, layers, x_table, y_table, lut, unused = RECORD.unpack_from(data, offset)
        at = offset + RECORD.size
        net = {
            "shown": numpy.array([height, width]),
            "factor": factor,
            "freqs": freqs,
            "sin_x": tables[x_table][0],
            "cos_x": tables[x_table][1],
            "sin_y": tables[y_table][0],
            "cos_y": tables[y_table][1],
            "lut": luts[lut][1],
            "palette": numpy.frombuffer(data, numpy.uint8, colours * 3, at).reshape(colours, 3),
        }
        at += colours * 3 + -(colours * 3) % 4
        for layer in range(layers):
            inputs, outputs = LAYER.unpack_from(data, at)
            at += LAYER.size
            net[f"b{layer}"] = numpy.frombuffer(data, "<i4", outputs, at)
            net[f"m{layer}"] = numpy.frombuffer(data, "<i4", outputs, at + 4 * outputs)
            net[f"s{layer}"] = numpy.frombuffer(data, numpy.uint8, outputs, at + 8 * outputs)
            at += 9 * outputs + -outputs % 4
            net[f"w{layer}"] = numpy.frombuffer(data, numpy.int8, outputs * inputs, at).reshape(outputs, inputs)
            at += outputs * inputs + -(outputs * inputs) % 4
        if zero or unused or offset % 4 or at != offset + size or luts[lut][0] != factor or net["w0"].shape[1] != 4 * freqs:
            raise SystemExit(f"paint.py: the record of `{name}` in the pack file is damaged; write the file again with --pack")
        found.append((name, crc, net))
    return found


def check(path):
    data = open(path, "rb").read()
    found = unpack(data)
    wrong = [name for name, crc, net in found if zlib.crc32(render(net).tobytes()) != crc]
    magic, pictures, tables, luts, zero = HEADER.unpack_from(data, 0)
    print(f"{path}: {len(data)} bytes, {pictures} pictures, {tables} tables, {luts} luts")
    print(f"{path}: {len(found) - len(wrong)} of {len(found)} pictures render to their CRC-32 from the packed bytes")
    for name in wrong:
        print(f"{path}: `{name}` renders to another picture than its CRC-32 says; write the file again with --pack")
    return 1 if wrong else 0


def fit(args):
    args.hidden = [int(n) for n in args.hidden.split(",") if n]
    started = time.time()
    target = read_ppm(args.target)
    height, width, _ = target.shape
    background = [int(args.background[at : at + 2], 16) for at in (0, 2, 4)]
    palette = palette_of(read_ppm(args.palette_from) if args.palette_from else target, args.colors, background)
    rows = -(-(height - 1) // args.factor) + 1
    columns = -(-(width - 1) // args.factor) + 1
    sin_x, cos_x = axis_tables(columns)
    sin_y, cos_y = axis_tables(rows)
    net = {
        "shown": numpy.array([height, width], numpy.int32),
        "factor": numpy.int32(args.factor),
        "freqs": numpy.int32(args.freqs),
        "sin_x": sin_x,
        "cos_x": cos_x,
        "sin_y": sin_y,
        "cos_y": cos_y,
        "palette": palette,
        "lut": lut_of(args.factor),
    }
    trained, float_loss, quantized_loss = train(args, target, palette, net)
    net.update(trained)

    painted = render(net)
    layers = len(args.hidden) + 1
    weights = sum(net[f"w{index}"].size for index in range(layers))
    wrong = (numpy.abs(painted.astype(numpy.int64) - target.astype(numpy.int64)).max(axis=2) > 48).mean()
    result = {
        "name": args.name,
        "shape": "-".join(str(n) for n in [net["w0"].shape[1]] + args.hidden + [len(palette)]),
        "freqs": args.freqs,
        "colors": len(palette),
        "palette": ["%02x%02x%02x" % tuple(int(v) for v in colour) for colour in palette],
        "factor": args.factor,
        "grid": [columns, rows],
        "shown": [width, height],
        "bytes": len(record_of(net, 0, 0, 0)),
        "mul_per_node": weights,
        "mul_per_node_after_first": weights - net["w0"].size,
        "mul_total_M": round(weights * rows * columns / 1e6, 2),
        "mul_total_after_first_M": round((weights - net["w0"].size) * rows * columns / 1e6, 2),
        "psnr": round(psnr(painted, target), 2),
        "wrong_pct": round(100.0 * wrong, 2),
        "float_psnr": round(-10.0 * math.log10(float_loss), 2) if float_loss == float_loss else None,
        "trained_psnr": round(-10.0 * math.log10(quantized_loss), 2),
        "seconds": round(time.time() - started, 1),
    }
    if args.out:
        numpy.savez(args.out, **net)
    if args.preview:
        gap = numpy.full((height, 8, 3), 255, numpy.uint8)
        write_png(args.preview, numpy.concatenate([target, gap, painted], axis=1))
    line = json.dumps(result)
    print(line, flush=True)
    if args.log:
        with open(args.log, "a") as log:
            log.write(line + "\n")
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--target", help="binary PPM at the shown size")
    parser.add_argument("--palette-from", help="the same picture rendered larger, to pick the palette from")
    parser.add_argument("--background", default="ffffff", help="first palette colour, six hex digits")
    parser.add_argument("--hidden", default="24,24", help="widths of the hidden layers")
    parser.add_argument("--freqs", type=int, default=5, help="sine and cosine pairs for each axis")
    parser.add_argument("--colors", type=int, default=8, help="largest palette size, background included")
    parser.add_argument("--factor", type=int, default=2, help="shown pixels for each computed node (1, 2 or 4)")
    parser.add_argument("--steps", type=int, default=6000)
    parser.add_argument("--float-share", type=float, default=0.4, help="share of the steps before quantization")
    parser.add_argument("--rate", type=float, default=3e-3)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--label-weight", type=float, default=0.02, help="weight of the palette label term; 0 turns it off")
    parser.add_argument("--device", choices=("auto", "cpu", "cuda"), default="auto")
    parser.add_argument("--threads", type=int, default=0, help="processor threads; 0 leaves the choice to PyTorch")
    parser.add_argument("--trace", type=int, default=0, help="print the training PSNR every this many steps")
    parser.add_argument("--out", help="integer network, .npz")
    parser.add_argument("--preview", help="PNG with the target and the integer output side by side")
    parser.add_argument("--log", help="file that gets one JSON line for this run")
    parser.add_argument("--name", default="")
    parser.add_argument("--pack", help="write this pack file from the networks of --list")
    parser.add_argument("--list", help="for --pack: lines of a label, a tab and its .npz, in directory order")
    parser.add_argument("--check", help="read this pack file back, render every picture and compare the CRC-32")
    args = parser.parse_args(argv)
    if args.check:
        return check(args.check)
    if args.pack:
        if not args.list:
            raise SystemExit("paint.py: --pack needs --list <file> with lines of a label, a tab and its .npz")
        entries = []
        for line in open(args.list):
            if line.strip():
                label, source = line.rstrip("\n").split("\t")
                entries.append((label, source, dict(numpy.load(source))))
        size = pack(args.pack, entries)
        print(f"{args.pack}: {size} bytes, {len(entries)} pictures")
        return 0
    if not args.target:
        raise SystemExit("paint.py: give --target <picture.ppm> to train, --pack <file> --list <file>, or --check <file>")
    fit(args)
    return 0


if __name__ == "__main__":
    sys.exit(main())
