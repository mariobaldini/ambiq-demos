//! The sums of the networks for the board. The compiler optimizes a whole program in one mode, and it makes the vector loops only
//! when it optimizes. So `kernels.zig` is built as a library of its own, which is optimized in the Debug image too.

pub const Plane = @import("kernels.zig").Plane;
pub const Dense = @import("kernels.zig").Dense;
pub const convolve = doodle_convolve;
pub const dense = doodle_dense;

extern fn doodle_convolve(plane: *const Plane) callconv(.c) void;
extern fn doodle_dense(layer: *const Dense) callconv(.c) void;
