# Limits of the theorems

`../README.md` lists the theorems. They are about the model; `CLAIM.md` relates the model to chips.

None says what a particular instruction does, nor that floating-point rounding is IEEE 754's. `RunsAreEx86`, `ProfileMonotone` and `InterpreterExact` hold for any instruction cycle, and `MemoryIsEx86` and `Ex86IsTso` are about memory alone. That steps keep `Regs.consistent` is tested, not proved.

## Memory order

- No theorem says that the machine reaches what the reference allows. All would hold if each fetch or jump waited for an empty buffer; `../example/` shows that a fetch does not.
- `RunsAreEx86` says nothing of what code fetches and page walks read, or of bytes that a page walk or an implicit update writes: of a descriptor, a leased control structure or a guest's interrupt requests. At the start no processor may hold bytes read ahead, or be about to miss a flag in the bytes compared. For other starts, and for processes, use `MemoryIsEx86`.
  - It takes each processor's events in the order they were issued, each piece of a torn access as an event, and a cache flush as the fence it made.
  - Stores and fences still buffered at the end may be missing from the reference's run. A store may be issued there, and land, earlier or later among the events of other agents.
  - So a load after a device's interrupt is not shown to see the device's store, unless the theorem is applied from a point in between. On AMD another processor may hold bytes read ahead at every such point.
  - A load answered by read-ahead, which carries the label `early`, keeps its place among the loads, stores, updates, fences, port accesses, faults and interrupts of its processor. It may pass others, such as APIC and MSR accesses, shootdowns and switches between host and guest. In the reference's run it may come earlier among the events of other agents, and so may LFENCE.
- The first half of `MemoryIsEx86` can be applied one step at a time. Then the reference serves no event before memory does, but it may serve buffered ones later. The second half needs two choices that both vendors' profiles allow (not proved here), so it leaves out `Profile.strict`, which is stricter than the reference.
- `Ex86IsTso` compares each agent's accesses and the final values, not how the agents interleave. It does not say that adding SFENCE or LFENCE leaves the outcomes unchanged. A byte used at two widths cannot be in a cell. It covers finite runs that start and end with empty buffers.
- Nothing here states that runs of `x86` are x86-TSO; deriving it from `RunsAreEx86` and `Ex86IsTso` is left to the client. No outcome of a program is proved forbidden.

## The encoder

- The theorems speak of decoding only: an instruction may still fault, or act differently on another vendor. Bytes whose decoding depends on a choice do not count.
- They are about `decodeBytes`: that a fetch of these bytes gives the instruction, and how long an encoding is, are left to the client. `Wp.cycle` in `../../x86-demo` does the first for one thread of a process.
- The encoder takes its features, W rules and displacement scales from the decoder's, so a mistake made in both would pass the proofs. Nor do they cover bytes that it never writes, such as most prefixes that change nothing, or which bytes are refused, or which `Dialect` a fetch uses. For all these the evidence is XED and the chips.
- That `encodings` includes the shortest bytes that decode to the instruction is tested, not proved. It does not for UD2 in 64-bit mode: it lists `0F 0B`, though `D6` (UDB) decodes to it too.
- `decodeBytes` reads bytes for one processor, and odd prefixes as tested chips do. A checker of untrusted code should also ask that the bytes be among the `portableEncodings` of the instruction. This refuses some bytes that GCC and Clang emit: NOPs of 10 bytes or more, `rep ret` and padded sequences for thread-local storage.
- The syntax omits the operands of Key Locker instructions other than LOADIWKEY, so the encoder writes fixed ones: register 0, or memory at RBX.
- For a numeric x87 instruction the caller gives the opcode and ModRM bits, and the encoder has no bytes for other values. In 64-bit mode without `Dialect.allSegments` an address names FS, GS or the `usualSeg` of its base. `baseline` has only the features listed: give it `Feature.basic` for x86-64.

## Statements about runs

These bound what a client can prove with `Defined`, `Fair` and `Outcome`. No theorem says that the machine has a fair run. No example proves `Defined` of the machine; `../../x86-demo` does so for a process.

- A device can always overwrite code or reset a processor, so `Defined` is meant for `closed` machines, where no port or MSR access sets a device going. A processor's counters, sensors, error reports and power feedback count as devices, as do firmware and a hypervisor (A35, A37), from which a `closed` run keeps nothing secret.
- Nothing shows what processors have cached or remember. A proof must cover every such state that the system may start in. Some are stuck at the first fetch, so a client must assume what is cached, or start as below. Others spoil an instruction until software resets the record: under `initKeepsCr8` MOV to CR8 may be lost before a WRMSR to TPR. A kernel needs a gate for the spurious vector unless the bound on `priorityRaced` rules it out. `Machine.reset` is stuck on a real board.
- `CLAIM.md` says under Statement what software can do so that the caches count as empty (A27). It takes code written for the purpose.
  - Page flags must be set and stores landed first. Then no page table may be written, nor RAM that has an executable mapping or that a processor may run before it is sure to serialize in the run, nor any RAM if a running processor has paging off.
  - Every running processor changes CR4.PGE twice with a barrier between, then waits without data, as on x2APIC registers, which may leave a vector requested. The proof starts inside that wait.
  - A processor that waits for a startup signal may still hold translations and stores.
  - `Fresh` also asks that VMX is off, GIF is set, no entry to a guest was tried since reset, NMIs are unblocked, and shootdowns and messages are done.
- Two programs with the same set of results may still differ on a chip, which may pick a different one for each, as XGETBV shows after VZEROUPPER. They agree if only one result is allowed.
- A machine is not `halted` while a processor is in MWAIT or still has a store to write to memory (HLT doesn't wait for stores), while a timer is held off only by its priority or an illegal vector, or while an interrupt that `Fair` does not promise may come, such as a spurious one.

What `Fair` does not promise:

- **Interrupts.** One that is pending and enabled may wait for any number of instructions. `Fair` promises it only if it stays the most urgent. Under `earlierVectorFirst` an earlier vector of its class may go first.
  - Nothing is owed to code that blocks it again and again, as a periodic handler, a system call, a load of SS (SDM 3A §7.8.3), STI or an exception does. Some hold off NMIs or INIT too.
  - Nothing is owed to an idle loop that follows MWAIT with CLI, or to code that is patched without end just after STI or a load of SS. A vector that recurs may starve all lower ones.
  - A kernel or hypervisor that must preempt such code needs a stronger premise, which must allow for chips that miss the short window that a write to CR8 or an end of interrupt opens, and that hold any event while a debug trap is due.
- **Messages.** They have no order or deadline. A proof that INIT and startup signals start a processor needs `withOrderedStartup`, and code that resends the startup signal until the processor answers.
- **Clocks.** They and the timers have no upper rate, so a processor's own timer may keep a program from running. On Intel a deadline may pass early (`deadlineWriteInterrupts`), and code that keeps writing the divisor may never see its count end. A loop that waits on the time-stamp counter ends unless a read comes so late that the counter has wrapped.
- **Devices.** A system with a device that never answers a port access has no fair run, though nothing is stuck.
- **Waits.** Under `Fair` the APIC timer runs during MWAIT, and a write that entry 42 of `MEMORY.md` counts (the line is physical; the APM says linear) ends it if the load before it read memory during the run. Ice Lake-SP (ICX143), Lunar Lake and Zen 1 can miss the store, and Linux works around this only on Lunar Lake.
- **Stores.** An unfenced non-temporal store may stay buffered.
- **Retries.** These need not end:
  - a loop that retries RDRAND, or TPAUSE or UMWAIT while they set CF, or code that keeps hitting a data breakpoint;
  - on AMD a loop that reads a page entry until two loads agree or it sees an accessed flag that its own walk set;
  - on Intel one that reads TPR or PPR until it shows a MOV to CR8, or retries URDMSR or UWRMSR after #GP while a stale translation refuses their bitmap.

  Under `legacyFormRestarts` an SSE string comparison such as PCMPISTRI may start again for as long as its loads disagree, and just after STI or a load of SS nothing is owed to it.
