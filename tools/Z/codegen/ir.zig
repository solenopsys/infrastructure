//! Postfix operations shared by all native targets.
pub const Op = union(enum) { first, second, literal: u64, add_wrap, sub_wrap, mul_wrap };
