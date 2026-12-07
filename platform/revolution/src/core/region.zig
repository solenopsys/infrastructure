const Message = @import("message.zig").Message;

pub const Permission = enum { read, write };
pub const Region = struct {
    id: u32,
    owner: u16,
    bytes: []u8,
    readable: bool = true,
    writable: bool = true,
};

pub const Registry = struct {
    regions: [16]?Region = @splat(null),

    pub fn register(self: *Registry, region: Region) !void {
        for (&self.regions) |*entry| {
            if (entry.*) |existing| {
                if (existing.id == region.id) return error.DuplicateRegion;
            } else {
                entry.* = region;
                return;
            }
        }
        return error.RegistryFull;
    }

    pub fn get(self: *Registry, id: u32, owner: u16, offset: u32, length: u32, permission: Permission) ![]u8 {
        for (&self.regions) |*entry| {
            if (entry.*) |region| {
                if (region.id != id) continue;
                if (region.owner != owner) return error.WrongOwner;
                const end = @as(u64, offset) + @as(u64, length);
                if (end > region.bytes.len) return error.OutOfBounds;
                if (permission == .read and !region.readable) return error.AccessDenied;
                if (permission == .write and !region.writable) return error.AccessDenied;
                return region.bytes[offset..@intCast(end)];
            }
        }
        return error.UnknownRegion;
    }

    pub fn readRef(self: *Registry, owner: u16, message: Message) ![]u8 {
        return self.get(message.region_id, owner, message.offset, message.length, .read);
    }

    pub fn writeRef(self: *Registry, id: u32, owner: u16, offset: u32, length: u32) ![]u8 {
        return self.get(id, owner, offset, length, .write);
    }
};
