const wire = @import("revolution-abi").ipc;
pub const ProgramId = wire.ProgramId;
pub const BlockId = wire.BlockId;
pub const Program = wire.Program;
pub const Kind = wire.Kind;
pub const Status = wire.Status;
pub const delivery_error = wire.delivery_error;
pub const Message = wire.Message;

pub const mailbox_count = 16;
pub const queue_capacity = 16;
pub const block_capacity = 128;

pub const MessageRing = struct {
    head: u32 = 0,
    tail: u32 = 0,
    messages: [queue_capacity]Message = @splat(.{}),

    pub fn hasRoom(self: *const MessageRing) bool {
        return (self.tail + 1) % queue_capacity != self.head;
    }

    pub fn push(self: *MessageRing, message: Message) bool {
        const next = (self.tail + 1) % queue_capacity;
        if (next == self.head) return false;
        self.messages[self.tail] = message;
        self.tail = next;
        return true;
    }

    pub fn pop(self: *MessageRing) ?Message {
        if (self.head == self.tail) return null;
        const message = self.messages[self.head];
        self.head = (self.head + 1) % queue_capacity;
        return message;
    }
};

pub const Mailbox = struct {
    program_id: ProgramId = 0,
    registered: bool = false,
    inbox: MessageRing = .{},
};

pub const MemoryBlock = struct {
    id: BlockId = 0,
    owner: ProgramId = 0,
    address: u64 = 0,
    length: u32 = 0,
    registered: bool = false,
};

pub const RouterBus = struct {
    submissions: MessageRing = .{},
    mailboxes: [mailbox_count]Mailbox = @splat(.{}),
    blocks: [block_capacity]MemoryBlock = @splat(.{}),
    delivered: u32 = 0,
    rejected: u32 = 0,
};

pub fn register(bus: *RouterBus, program_id: ProgramId) bool {
    if (program_id == 0) return false;
    for (&bus.mailboxes) |*mailbox| {
        if (mailbox.registered and mailbox.program_id == program_id) return true;
    }
    for (&bus.mailboxes) |*mailbox| {
        if (!mailbox.registered) {
            mailbox.program_id = program_id;
            mailbox.registered = true;
            return true;
        }
    }
    return false;
}

pub fn registerBlock(bus: *RouterBus, id: BlockId, owner: ProgramId, address: [*]u8, length: u32) bool {
    if (id == 0 or owner == 0 or length == 0) return false;
    var owner_registered = false;
    for (&bus.mailboxes) |*mailbox| {
        if (mailbox.registered and mailbox.program_id == owner) owner_registered = true;
    }
    if (!owner_registered) return false;
    for (&bus.blocks) |*block| {
        if (block.registered and block.id == id) return false;
    }
    for (&bus.blocks) |*block| {
        if (!block.registered) {
            block.* = .{
                .id = id,
                .owner = owner,
                .address = @intFromPtr(address),
                .length = length,
                .registered = true,
            };
            return true;
        }
    }
    return false;
}

pub fn unregisterBlock(bus: *RouterBus, id: BlockId, owner: ProgramId) bool {
    for (&bus.blocks) |*block| {
        if (block.registered and block.id == id and block.owner == owner) {
            block.* = .{};
            return true;
        }
    }
    return false;
}

pub fn getBlock(bus: *const RouterBus, id: BlockId, owner: ProgramId, offset: u32, length: u32) ?[]u8 {
    for (&bus.blocks) |*block| {
        if (!block.registered or block.id != id or block.owner != owner) continue;
        if (offset > block.length or length > block.length - offset) return null;
        const address: [*]u8 = @ptrFromInt(block.address + offset);
        return address[0..length];
    }
    return null;
}

pub fn send(bus: *RouterBus, message: Message) bool {
    return bus.submissions.push(message);
}

pub fn receive(bus: *RouterBus, program_id: ProgramId) ?Message {
    for (&bus.mailboxes) |*mailbox| {
        if (mailbox.registered and mailbox.program_id == program_id) return mailbox.inbox.pop();
    }
    return null;
}

pub fn receiveReply(bus: *RouterBus, endpoint: ProgramId, peer: ProgramId, request_id: u32, kind: u16) ?Message {
    for (&bus.mailboxes) |*mailbox| {
        if (!mailbox.registered or mailbox.program_id != endpoint) continue;
        const inbox = &mailbox.inbox;
        var cursor = inbox.head;
        while (cursor != inbox.tail) : (cursor = (cursor + 1) % queue_capacity) {
            const reply = inbox.messages[cursor];
            if (reply.source != peer or reply.request_id != request_id or
                (reply.flags & delivery_error == 0 and reply.kind != kind)) continue;
            while (cursor != inbox.head) {
                const previous = (cursor + queue_capacity - 1) % queue_capacity;
                inbox.messages[cursor] = inbox.messages[previous];
                cursor = previous;
            }
            _ = inbox.pop();
            return reply;
        }
        return null;
    }
    return null;
}

/// Route a bounded number of descriptors per cooperative scheduler tick.
pub fn dispatch(bus: *RouterBus, budget: usize) void {
    // Visit accepted descriptors once. Restore blocked commands at the front
    // in their original order, while still servicing other destinations.
    var deferred: [queue_capacity]Message = undefined;
    var deferred_count: usize = 0;
    const available = (bus.submissions.tail + queue_capacity - bus.submissions.head) % queue_capacity;
    for (0..@min(budget, available)) |_| {
        const message = bus.submissions.pop() orelse break;
        var blocked = false;
        for (deferred[0..deferred_count]) |previous| {
            if (previous.target == message.target) {
                blocked = true;
                break;
            }
        }
        if (blocked) {
            deferred[deferred_count] = message;
            deferred_count += 1;
            continue;
        }
        var routed = message;
        var source_registered = false;
        var destination: ?*Mailbox = null;
        for (&bus.mailboxes) |*mailbox| {
            if (mailbox.registered and mailbox.program_id == message.source) source_registered = true;
            if (mailbox.registered and mailbox.program_id == message.target) {
                destination = mailbox;
            }
        }
        if (!source_registered) {
            bus.rejected +%= 1;
            continue;
        }
        if (destination) |mailbox| {
            var block_to_transfer: ?*MemoryBlock = null;
            if (message.block_id != 0) {
                for (&bus.blocks) |*block| {
                    if (block.registered and block.id == message.block_id) {
                        block_to_transfer = block;
                        break;
                    }
                }
                var transfer_status: u32 = 0;
                if (block_to_transfer == null) {
                    transfer_status = @backingInt(Status.no_block);
                } else if (block_to_transfer.?.owner != message.source) {
                    transfer_status = @backingInt(Status.access_denied);
                    block_to_transfer = null;
                } else if (message.offset > block_to_transfer.?.length or message.length > block_to_transfer.?.length - message.offset) {
                    transfer_status = @backingInt(Status.out_of_bounds);
                    block_to_transfer = null;
                }
                if (transfer_status != 0) {
                    routed.status = transfer_status;
                    bus.rejected +%= 1;
                    if (!returnErrorToSender(bus, routed)) {
                        deferred[deferred_count] = message;
                        deferred_count += 1;
                    }
                    continue;
                }
            } else if (message.length != 0 or message.offset != 0) {
                routed.status = @backingInt(Status.no_block);
                bus.rejected +%= 1;
                if (!returnErrorToSender(bus, routed)) {
                    deferred[deferred_count] = message;
                    deferred_count += 1;
                }
                continue;
            }
            if (mailbox.inbox.push(routed)) {
                if (block_to_transfer) |block| block.owner = message.target;
                bus.delivered +%= 1;
                continue;
            }
            // The accepted descriptor retains ownership until delivery. Retry
            // later without losing the command or its completion.
            deferred[deferred_count] = message;
            deferred_count += 1;
            continue;
        } else routed.status = @backingInt(Status.no_address);

        bus.rejected +%= 1;
        if (!returnErrorToSender(bus, routed)) {
            deferred[deferred_count] = message;
            deferred_count += 1;
        }
    }
    while (deferred_count > 0) {
        deferred_count -= 1;
        bus.submissions.head = (bus.submissions.head + queue_capacity - 1) % queue_capacity;
        bus.submissions.messages[bus.submissions.head] = deferred[deferred_count];
    }
}

fn returnErrorToSender(bus: *RouterBus, message: Message) bool {
    for (&bus.mailboxes) |*mailbox| {
        if (mailbox.registered and mailbox.program_id == message.source) {
            var response = message;
            response.source = message.target;
            response.target = message.source;
            response.flags |= delivery_error;
            return mailbox.inbox.push(response);
        }
    }
    return true; // Unregistered senders cannot receive a rejection.
}
