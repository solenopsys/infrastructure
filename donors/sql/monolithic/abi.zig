pub const database_capacity = 2 * 4096;
pub const magic = "SQL1";

pub const Request = extern struct {
    magic_bytes: [4]u8 = magic.*,
    mode: u32 = 0, // 1=create, 2=verify serialized database
    status: u32 = 0,
    error_code: i32 = 0,
    row_count: u32 = 0,
    image_size: u32 = 0,
    image: [database_capacity]u8 = @splat(0),
};
