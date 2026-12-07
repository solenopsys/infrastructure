//! Privileged guest MMU operations. The VM's stage-2 mappings belong to the hypervisor.
const contract = @import("revolution-abi").hal;
pub const Platform = contract.Platform;
pub const AddressSpace = contract.AddressSpace;
pub const Range = contract.Range;
pub const Rights = contract.Rights;

pub fn Interface(comptime Backend: type) type {
    return struct {
        pub const platform = Backend.platform;
        pub const supports_address_spaces = Backend.supports_address_spaces;

        pub fn createAddressSpace() !AddressSpace {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.createAddressSpace();
        }

        pub fn map(space: AddressSpace, range: Range, physical: usize, rights: Rights) !void {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.map(space, range, physical, rights);
        }

        pub fn unmap(space: AddressSpace, range: Range) !void {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.unmap(space, range);
        }

        pub fn protect(space: AddressSpace, range: Range, rights: Rights) !void {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.protect(space, range, rights);
        }

        pub fn switchAddressSpace(space: AddressSpace) !void {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.switchAddressSpace(space);
        }

        pub fn tlbFlush(space: AddressSpace, range: Range) !void {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.tlbFlush(space, range);
        }
    };
}

pub fn WithoutAddressSpaces(comptime kind: Platform) type {
    return Interface(struct {
        pub const platform = kind;
        pub const supports_address_spaces = false;
    });
}
