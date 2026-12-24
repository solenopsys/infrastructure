const rt = @import("rutineset");
const base = @import("root.zig");
pub const bh = @import("behemoth-rutines");
pub const State = base.State;

pub fn init(runtime: *rt.Runtime, state: *State, service: *bh.Service) rt.Error!void {
    try runtime.init(&base.services, .trusted, state);
    try service.install(runtime);
}

test {
    _ = @import("tests/behemoth_test.zig");
}
