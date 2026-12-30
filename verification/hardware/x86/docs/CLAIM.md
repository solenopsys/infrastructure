# What the model claims

Whatever a real system does, some run of `x86 cfg` does too, up to the first stuck state or failed assumption, if `cfg` is valid and, apart from its profile, true of the system. The run has the same

- registers and status after each instruction or delivery (but for values that A38 excuses),
- instructions,
- port and device events,
- and RAM whenever every processor is stopped and all stores have landed.

Its clocks follow the system's counters, a little behind or ahead where RDTSC runs out of order (28), and no order is claimed between their ticks and port or device events. `Chip/Claim`, Statement below and the end of Start state this in full, in prose.

Numbers in parentheses are entries of `MEMORY.md`.

## Main limits

- **Tested, not proved.** The tests on chips ran on server parts only and left out the newest extensions. They are not part of this repository, whose checks miss most wrong results of instructions.
- **Not free of errors.** Like any model of this size it has bugs and lacks cases, and the claim is false where one shows.
- **One-sided.** The model also allows runs that no chip has, so a program that refines another in the model need not match it on a chip.
- **Silent on side channels.** It says nothing of timing, caches, power or speculation, and a processor's requests do not bound what a chip touches. A value that the model leaves free may depend on secrets, so a statement about two runs carries over only if it holds of every pair.
- **Starts from a state that no program can read.** A proof must assume what is under way and, unless software has just emptied the caches, what is cached. It must cover every value of what processors remember (`Chip/Claim`, Statement, A27).
- **Ends where a processor is stuck.** Device memory, transactions and code that changes without serializing are examples (`COVERAGE.md`). On Intel that includes any code that another processor or a device wrote since this one last serialized (SDM 3A §11.1.3). If only user code is stuck the rest goes on, under A42 and A43, which is not tested.
- **Ends where an assumption fails.** A1 to A49 below are stronger than the manuals, and set aside machine checks, system management mode and chip bugs. A process can aim at these rows to end the claim, so it does not show that a kernel confines hostile code.
- **False in rare runs.** A thing that an assumption lets pass unseen may be matched only in another order, state or outcome than the real one, so that later no run matches, as in an endless spin on an old value. We saw this in the model only.
- **Follows chips against a manual** in the cases that `COVERAGE.md` lists as narrower.
- **No progress.** The run is not claimed to be `Fair`, and `Fair` sets no deadlines (`THEOREMS.md`).
- **Not enough for stock Linux.** It runs code that is stuck, and relies on more than any valid profile gives.
- **Not enough to confine a guest.** A guest can always end the claim. A claim that starts after a processor tried to enter a guest may end at a later entry (`COVERAGE.md` has the cases). `GUESTS.md` adds the assumptions for guests.

## Map

This section is a guide and assumes nothing.

The claim is about Intel's processors from Haswell and AMD's from Zen, bare or virtual, with exceptions; many are untested (Scope). The profile says how chips behave where they differ. A configuration is held to one of two levels of evidence: `manual` starts from the vendor's manual, and `measured` also fixes what tests settled for a named family. Much software needs more than `manual` gives, and some more than either.

| Assumptions | Rows (numbers have gaps) | Software can break | `x86-user` cites | Subject |
|---|---|---|---|---|
| Accesses | A1–A10 | A3, A6 | A1–A5, A7–A10 | how loads and stores split, repeat, merge and reorder |
| Paging | A11–A19 | A16–A17, A19 | A11–A15, A18–A19 | walks, their marks, shootdowns, memory types |
| Code | A20–A21 |  | A20–A21 | fetching code that changes |
| System registers | A22–A26 | A22, A25–A26 | A22–A25 | MSR and clock accesses, counters, tracing, memory keys |
| Start | A27 | A27 |  | what earlier software left behind |
| Platform | A28–A35 | A28, A30–A35 | A28, A31, A34–A35 | devices, APIC, resets, machine checks, firmware |
| Hypervisor | A37–A41 | A37, A40 | A40 | how one outside the model shows |
| Stuck user code | A42–A43 | A42 | A43 | what it can still reach and change |
| Errata | A44–A49 | A45 | A44–A49 | defects, sound parts |

- **Kernels**, and other code proved on this machine, rely on every row. Software can try to make more rows fail than those shown, and ordinary code can meet defects.
- **Hosts** of virtual machines also rely on what `GUESTS.md` assumes.
- **User programs** proved in `../../x86-user` rely on its claim, on the rows it cites, and on what their system lists.

# Details

## Statement

`Chip/Claim` states the claim, about runs from a state `s` of the system. Three of its parts are here instead. They are not among the assumptions, and the last is the one exception to the paragraph Until of `Chip/Claim`. A fourth is at the end of Start.

**Virtual machines.** `Virt` records a history that a system does not show, so `s` takes it as follows.

- A processor in VMX root operation has `Virt.ofRoot` of its VMXON region, its active structures as it holds them, and memory as it sees it. Any other has `Virt.initial` with the system's GIF.
- Either has `pastUnknown` and `saveAreaUnknown` set if it ran VMLAUNCH, VMRESUME or VMRUN between its last RESET (not INIT) and `s`.
- One that starts in a guest which the system hosts, or stopped by a failed exit, counts as stuck. Without `Config.ValidVmx`, so does a kernel at any VMX instruction. SVM has no such condition, so a theorem has to assume, for example, that VM_HSAVE_PA exists and is each processor's own (`lacksMsr`, `msrScope`).

**Empty caches.** Under A27 the claim also holds with a processor's `tlb`, buffer, `readAhead` and `prefetched` empty, if it ran a MOV to CR4 that changed PGE, outside guests that the system hosts, and both of these hold. System management mode and a hypervisor outside the system count only by the writes to RAM that A35 and A37 keep in the run.

- The model cannot be stuck on that move or on what the processor ran since. Since the move it took no exception, interrupt or INIT, ran no SFENCE, MFENCE, VMX instruction or instruction that uses or names data in memory, and wrote no register in `Paging`.
- Since the move began, nothing has written or changed
  - a table of any level that its CR3 leads to,
  - RAM that these map at some address without no-execute,
  - a page of RAM that `Req.fetch` may read up to and including the first instruction after `s` that completes and always serializes in the model,
  - or any RAM if paging is off.

  A walk that sets a flag writes.

**Stuck user code.** The exception rests on how processors isolate user code and is not tested. If a processor is stuck in an instruction of user code, the others go on.

- The stuck one stands still in the run, and a device that the system does not have makes its writes to RAM and sends its interrupts, so the run is not `closed`. These are ones that user code, an entry to the kernel or an event could make.
- The claim goes on once that processor is as `s` asks and past outdated code, or at the latest when the kernel's first instruction starts, after any trap that the entry owes. That processor's part of the state is then taken afresh from the system. User code counts as stuck until then.
- `Virt` is kept, but forgets its branch records. `guestTlb`, what it read early and what a system does not show are as modelled user code and events could leave them.
- The exception does not cover a guest that the model runs.

## Scope

- **Covered:** Intel's processors from Haswell (small cores from Gracemont) and AMD's from Zen, bare or in a virtual machine, with no extension newer than the manuals listed under Sources in `../README.md`. A processor that reports a CPUID bit in `Feature.unknown`, or a feature that neither it nor a hypervisor provides, is not covered. Nor is a system where an unlisted feature works on only some of the processors that leave it unlisted, or any other that `Config.Valid` refuses, such as a part with LWP, or with AVX10 but AES turned off.
- **Tested:** only the server parts in `Chip/Chip` and a few like them.
- **Never tested:** Haswell, Broadwell, small cores and client parts.
  - We ran no chip on APX, AVX10.2, SHA512, SM3, SM4, AVX-IFMA, AVX-VNNI-INT8 and INT16, AVX-NE-CONVERT, CMPccXADD, MOVRS, the newer AMX instructions, VBITREV, VBMACOR and VBMACXOR, PREFETCHRST2, FRED, LKGS (on AMD the model follows the SDM, because the APM gives only its CPUID bit), NMI-source reporting, MWAIT without a monitor, LASS, Intel's address tags, enabled URDMSR and UWRMSR, RDMSRLIST, WRMSRLIST, WRMSRNS, or RDMSR with an immediate.
  - Nor did we test the effect of HRESET, PCONFIG, PBNDKB and most MSRs held by the platform, or the faults of AADD, AAND, AOR, AXOR and the enclave and Key Locker instructions.
  - Few cases ran port breakpoints, breakpoint masks, XSAVES of supervisor state or AMD's extensions to the interrupt controller.
  - Some corner cases ran on one vendor's chips or on none. `GUESTS.md` has the list for guests.

## Levels of evidence

A configuration is held to one of two levels of evidence. It is `Config.Valid` for a level if its profile allows at least that level's behaviours, and `Config.Exact` if it allows just those.

**`manual`** allows what the vendor's manual allows, less the assumptions below and in `GUESTS.md` and the rules that `COVERAGE.md` lists as narrower. Some of these come from tests. It adds behaviour that the vendor's chips showed beyond the manual. Its profile is the vendor's side of `Chip/Standing`, with no choice settled.

**`measured`** names the true family of every processor, which a hypervisor may misreport. Apart from `Vendor.chipFeatures`, it does not fix which features the processor has. A family can only narrow its vendor's profile, so a chip that departs from a rule or quirk where no choice allows it needs a change to `manual`.

- It settles what `Chip/Standing` lists as never or always seen on that family. A few rows, for what a hypervisor may carry out itself, stay open under a hypervisor in every profile (`showsBare`).
- Many named choices still stay as under `manual`: 96 to 136 of 341 on an Intel family, and 130 to 337 of 382 on an AMD one.
- It fixes most undefined results. Under `Choice.free` such a flag or result is any value. Without it, the value is the processor's own function of the operands and the old flags, which `Chip/Results` gives; `Chip/Standing` names the families that confirmed it. There is none for a failed RDRAND, or for CPUID above the last leaf under a hypervisor or at leaf 5 while MONITOR is off. Where VERW runs in an 8086 mode, ZF is as in protected mode.
- It gives RCP, RSQRT, VRCP14, VRSQRT14, VRCPPH and VRSQRTPH the exact values in `Chip/Estimates`, and the x87 functions those in `Chip/AmdFunctions` and `Chip/IntelFunctions`. These were fitted to outputs. Before it rounds, an x87 function errs by less than 7 parts in 2^68, or 14 for the logarithms and F2XM1 (`ChipResult.slack`). The x87 functions and the double-precision estimates were checked only on samples. The BF16 estimates stay the processor's own functions, within their bounds.
- Whether XSAVE and XGETBV count a component in its initial state as in use stays free, since chips decide it from history that the model does not keep.

In a sample of 104 million instructions from Ubuntu packages, each taken alone in 64-bit mode, we found more than one result for 9% under `manual` and for at most 0.011% on a named family. The sample leaves out system, far, I/O and segment-prefixed forms, and up to 1.4% of it never completed or was stuck. For the state at a fault we took 56 million memory instructions, made one instance of each form fault, and weighted it by how often the form occurs. We found more than one result for 3.7% on Zen 1, 2.0% on Zen 2 and under 0.02% on the others, and 21% never completed. These are lower bounds.

`measured` trusts our tests on chips.

- They ran on one to three parts of each family, in KVM guests and, for nine families, on bare metal, with few microcode and firmware settings. KVM guests may break A38 and, when the host pages, A41.
- Over a fifth of the settled entries rest on only one of two test suites, and almost three quarters have distinct cases from only one.
- Some answers of chips were set aside, as when the model is stuck, an assumption such as A38 covers them, a kernel or the test changed them, or the search for a run did not end. Many were sorted by class, and for a few the cause is inferred or unknown. They count neither for nor against a row, and "never", "always" and "none" in these documents and in `Chip/Standing` leave them out.
- Under the assumptions, `measured` takes the settled entries to hold bare or virtual, for every part of the family, the vendor's microcode that was current in December 2026 or later (some tests ran on older), every firmware setting and any number of threads per core.
- A fixed result is settled for a family on 20 distinct cases and none against, unless no case can reach it, and a race on 10,000 rounds. Reruns with other flags count, a row's instructions are counted together, and some cases were judged by hand. A test can only fail to show a race, and larger ones missed cases that were seen later. New cases overturned some fixed results too.
- A fixed result may fail rarely: one, now left free, did so once in 200,000 runs, and up to once in 1,000 beside a busy thread. On the nine families, under 5% of the settled entries rest on fewer than 100,000 runs. Without the runs that repeat a case, 85% rest on fewer than 100,000 and 43% on fewer than 1,000.
- Many rows were not tried in every mode, in kernel code or on two threads of a core. Zen 1 and 2 ran only user code, in guests.
- CPUID does not give the configuration of a guest: two guests named an older family, and most ran features that it did not list.

## What software relies on

Much software needs more than `manual` gives. A proof about it needs a profile without the choices below, from a family on which `Chip/Standing` drops them or as a further assumption.

### Open results

The manuals leave these open. A profile with the choice allows other results; one without it gives the usual value.

| Choice | Usual value | Needed by, for example |
|---|---|---|
| `sarFreesOverflow` | OF is clear after SAR by more than one | OpenBLAS loops |
| `outsideDomainFree` | F2XM1, FYL2XP1 and the trigonometric instructions treat an operand outside their domain alike on all measured chips | |
| `upperHalvesLost` | 64-bit code finds the upper halves of registers as if the narrower code had run in 64-bit mode, except that RSP's may be clear | Linux, signals of 32-bit processes |
| `legacyUpperHalvesLost` | the same for code that ran before long mode was turned on; a task switch clears them, but leaves them open under `taskEffectsFree`, under a hypervisor, or if it faults while it saves or loads | Linux, starting a processor |
| `initUpperHalvesFree` | INIT clears the upper halves of RAX to RDI | |
| `pagingOffLosesRegisters` | the general and vector registers from 8 on keep their values while long mode is off; a task switch that refuses a task descriptor or CR3 part-way (#GP or #TS) leaves R8 to R11 open in every profile | FreeBSD, switching to five levels of paging |
| `doubleFaultFrameFree` | a double fault saves the CS and RIP of the instruction that faulted | Linux, returning to a 16-bit stack |
| `framePaddingFree` | outside long mode, delivery pads the selectors it pushes with zeros | |
| `deadlineWriteInterrupts` | the deadline timer interrupts only once its deadline has come (errata ADL071, SPR124 and EMR120; below) | |
| `initLowered` | a command to lower INIT does nothing | NetBSD, OpenBSD |
| `syscallMsrHalfCounts` | FMASK accepts a value with its upper half set | FreeBSD, on resume |
| `free controlMove`, `free modeChange` | a move from or to a control register keeps the flags | KVM before Linux 4.15; iPXE, leaving protected mode |
| `cr3DropsUnused` | CR3 keeps low bits that the paging mode does not use | OpenBSD, which loads its PAE root first |
| `unsetCodesFree` | an x87 instruction keeps the condition codes that it does not set | clang's 32-bit comparisons |
| `fetchBitNeedsNxe` | without no-execute paging, a data fault is not reported as a fetch | |
| `faultSkipsBuffer` | a page can be used once the processor has stored its entry | |
| `nmiAfterSti` | an NMI waits for the instruction after STI, outside FRED and guests that the model runs (against APM 3 STI; not tested with NMIs from devices) | Linux, going idle |
| `fredDropsStiDelay` | under FRED, the return from an NMI just after STI restores the delay | |
| `apicErrorsFree` | the APIC's error register never shows an unaccepted message or a bad address, and no such refusal raises or disarms its interrupt, so software must cause none | Linux, starting a processor |
| `plainTrapsInexact` | for an unrepeated instruction on data, a data breakpoint traps exactly after loads and stores of its bytes, if only one address maps them, and DR6 names it | watchpoints under Linux (for plain accesses only Ice Lake settles the choices involved) |
| `systemTrapsInexact` | the same for system instructions, cache flushes of its bytes and delivery to the kernel | watchpoints under Linux |
| `debugTrapsInexact` | the same for the rest, such as repeated strings, gathers and the like that fault part-way, port breakpoints, task switches, bytes mapped twice, and a load of SS with the instruction after it, unless that faults | watchpoints under Linux |
| `kernelBranchStepFree` | outside FRED, stepping on branches counts a system call or return as single-stepping does, and no entry to a handler; INT in virtual-8086 mode under CR4.VME may go either way, and through a task gate under `taskEffectsFree` or a hypervisor | Linux, block stepping |
| `longBreakpointFree` | outside long mode, a breakpoint of length 8 matches as on the vendor's chips | |
| `trapReportFree`, `trapResumeFlagFree` | when no access came near watched bytes, DR6 names only code breakpoints that match (disabled ones under `disabledSlotsReported`), and the frame has RF as it was | |

Under `deadlineWriteInterrupts` a handler that arms the timer again may run for ever, and a deadline set while masked may be gone before it comes. Five Intel families at times interrupted at once when the new deadline was very far, and Sapphire and Emerald Rapids then dropped the deadline. All six were at times a little early.

### Orders that measured chips keep

`Chip/Standing` drops these on chips that never showed them. Each line says what then holds.

- `scatterOverlapReorders` (9): the highest overlapping lane wins, as x264 needs.
- `tearInsideWord` (3): an unmasked vector move or non-temporal store that starts at a multiple of 8 keeps each 8 bytes whole. Go's collector needs this and whole string elements, which Zen 3 is not credited with.
- `tornMoveTranslatesLate` (13): a torn wide move leaves nothing if it faults.
- `tearIntoBytes` (3): other torn accesses are cut only at the few places that entry 3 lists.
- `tearInsideLine` (2): an access is cut only at the end of a line, and a store also in its middle unless `storeTearsMidLine` is dropped too.
- `loadsReorder`, `storesReorder` (2, 8): the parts of an operand or frame are loaded, or stored, in one order. Neither this nor `tearInsideLine` covers accesses made byte by byte (3). This also leaves out BOUND, save areas (except the stores of FSAVE and FSTENV) and the frames of IRET, far RET and real mode.
- `laterFaultFirst` (8, 13): a fault waits for the earlier accesses of its instruction, and an operand is translated in rising order, perhaps twice.
- `nonTemporalLoadsReorder` (17): MOVNTDQA is an ordinary load.

It also drops `staleOwnCode` (37); tears, repeats, reorderings and optional accesses from entries 1, 3, 5, 6, 11 to 13, 32 and 39 to 41; and some ways to pass buffered stores from entries 25, 26, 34 to 36 and 39.

### Narrowings

These four are valid under neither level, except that the third changes nothing on Intel. The first also drops a choice that Skylake and Cascade Lake always show. A proof that uses one assumes more than the claim.

| Narrowing | Drops | Needed by, for example | Fails on |
|---|---|---|---|
| `withExactTraps` | `debugTrapsInexact`, `plainTrapsInexact`, `systemTrapsInexact`, `trapReportFree`, `longBreakpointFree`, `disabledSlotsReported`, `trapResumeFlagFree`, `exitDropsHeldStep` | watchpoints under Linux | Skylake, Cascade Lake, and corners elsewhere (below) |
| `withCurrentCode` | `staleCode`, `staleOwnCode`, `streamedCodeMissed` | the Java virtual machine, to publish new code to other threads, and Linux, which changes code without stopping it (37, 38) | chips of both vendors |
| `withOrderedShootdowns` | `invlpgbPassesIssuer`, `invlpgbPassesTarget`, `invlpgbKeepsCode` | Linux, to unmap and reuse a page (36) | Zen 3 to 5, between INVLPGB and the end of TLBSYNC; the dropping of code is not tested |
| `withOrderedStartup` | `startupUnordered`, `apicErrorsFree` | every kernel, to start a second processor (26) | not seen to fail on six Intel parts and Zen 3 to 5; it still lets INIT pass a startup signal |

- Data breakpoints of other Intel parts are inexact for STOS, a write to DR7, a fault that exits or an interrupt before #MF after a load of SS, for bytes mapped twice, and under errata SKX54, SPR93 and SPR97. Some traps are inexact on AMD.
- In every profile a repeated INS or OUTS or an MSR list that faults part-way may lose the hits of its finished part, and so may any instruction in the delay after a load of SS or, on AMD, STI. While data or port breakpoints are on, `withExactTraps` also drops `repOutlivesCode` (not tested), and after a hit `repProbesTarget`.
- Chips differ on unselected lanes of masked accesses, unused halves of unpacks, and MONITOR.
- The model itself loses the hits of an ERETS or ERETU that ends a stepped call. Under `loadsReorder` it may also report a word that `readingAhead` read and nothing used (39).

### Linux

No valid profile lets stock Linux be proved correct. Among what it needs are `withOrderedStartup` and the usual answers to several open results above; on AMD `withOrderedShootdowns` and one fixed answer to `nullSelectorKeepsBase`; on Intel no `patchUndefined`. On a real chip's configuration it gets stuck while it boots, at device memory, disabling caches, loading microcode or a hypervisor's MSRs. `../../x86-run` boots Linux 6.12, 7.0 and 7.2 on a board, and with options, that avoid these.

## Assumptions

Here the machine is stronger than the manuals. A proof about the machine relies on these, and the claim ends where one first fails. Most speak of chips, firmware or the hypervisor alone; among those never tested are A43 and, on AMD, the first sentence of A8, and A23 is barely tested across processors. Software can break those marked †, and can try to make A38, A41, A43, A44, A46, A48, A49 and the rest of A22 fail. The machine does not notice.

### Accesses

- **A1.** Each push and operand is one access, except a far pointer, table register, pair of bounds or 80-bit number (two), a save area (one or two per field) and a masked vector (one per lane) (3).
- **A2.** A load is visibly repeated only if entry 5 names it or the machine may repeat it (6). A store of one operand, other than a string element, is visibly repeated at most once in one attempt, and only if it is wider than 8 bytes and made in pieces (6).
- **A3.** † Take the reads outside the virtual APIC that one delivery, far transfer, IRET, segment load or query, INS, OUTS or shadow-stack instruction makes or causes. On AMD no race with other agents shows an order among them that the machine lacks (8, 39). Tests showed several such orders, which we then added.
- **A4.** A repeated string instruction that starts with RF set counts at least one element before an interrupt or trap stops it (6). A masked store that starts with RF set does not start over by a new fetch (not tested).
- **A5.** Only adjacent stores are merged (7).
- **A6.** † No translation of an unselected lane, cached or not, leads to a page that is not RAM, for the machine or for a guest. Outside guests this binds only write-back pages (12).
- **A7.** Non-temporal stores never pass older loads (14), are atomic if they fit in an aligned 8 bytes (15) and never land inside a locked instruction (16). On Intel MOVNTDQA is ordered as a plain load (17).
- **A8.** A locked instruction drains before a later APIC write (22). An update of a shadow-stack token drains like one (39). An OUT waits for older stores, as SDM 3A §11.2.5 says and SDM 1 Table 20-1 does not (27).
- **A9.** An aliased block copy misbehaves only on bytes that it both reads and writes, 1 to 63 bytes apart and with no interrupt, fault or change of mapping between (40).
- **A10.** Later loads do not pass MONITOR (42).

### Paging

- **A11.** The load of an unlocked read-modify-write uses a translation that permits the write, except in ARPL and the header of XSAVE, which the model translates apart (32).
- **A12.** A write through an old clean translation completes only if it marked an entry for the same page that permits it (SDM 3A §5.8 names the race; APM 2 §5.4.2 promises the mark). No mark passes a store to its entry across MFENCE (35). A store that an elided lock undoes leaves no dirty flag (against SDM 1 §17.3.9.2), and the page of the lock itself gets one (neither tested).
- **A13.** A data access does not fault on a missing or malformed entry read before the access, except a top entry of PAE paging (34).
- **A14.** On Intel a load comes after the walks of older accesses, which SDM 3A §11.2.3.1 leaves unordered (34).
- **A15.** On AMD a load comes after the dirty flags that older stores set in the first table, and other processors see the accessed flags that older loads set before it, against APM 2 §5.4.2 (35).
  - It passes no walk
    - across an RDMSR of the real APIC (`Msr/ApicMsr`),
    - across the start of an entry to the kernel (but it may miss a flag after a software interrupt, a system call or a call gate),
    - across an IPI or a store to EOI or TPR under AVIC,
    - or once its processor has ended its part of an INVLPGB. For one that another processor sent, only the walk of an older store was tested, on Zen 4 and 5.
  - It misses no flag once a load older than the access that set the flag has seen it. On one processor, Zen 3 to 5 never let such an older load see the flag, and the machine allows the miss in some runs.
  - It misses a flag only in a byte that holds the value the walk left, and then also those set later in the bytes that it reads, which is untested (34).
- **A16.** † Memory types:
  - In a guest, a walk made without an access finds tables only in write-back RAM, as software links no others (32).
  - RAM is what the memory type ranges or the hypervisor leave write-back, less what `Config.ramPage` and A26 exclude. Where nothing is stuck, processors read uncached memory only when asked, and unasked reads of the other types have no effect.
  - A large page over several memory types gives each byte its own type (undefined in SDM 3A §14.11.9 and APM 2 §7.7.4; firmware and kernels map such pages).
- **A17.** † The cache bits of CR3 do not change how the top table of PAE paging is read (SDM 3A §5.9.2; APM 2 §5.2.1 lets them).
- **A18.** A task switch checks the top entries of PAE paging with ordinary loads (36). A task segment that crosses a page is translated page by page, against an older SDM that Linux quotes.
- **A19.** Unless it runs in another context or guest than the one named, a processor ends its part of an INVLPGB between instructions, before any later load, though APM 3 TLBSYNC covers only instructions that use the dropped translations (36). That also ends accesses through those of its pages that another INVLPGB has dropped (not tested).
  - † If an INVLPGB flushes a second table, no present entry that it covers changes until its TLBSYNC ends, except by the issuer's older stores or a walk's flags.

### Code

- **A20.** With paging or a second table on, AMD fetches code only through an executable translation, cached or not; APM 2 §7.6.1 asks for serializing (38).
- **A21.** Code that changes:
  - An instruction does not mix old and new bytes of one aligned 8 (38; promised by AMD only).
  - AMD never runs code older than code it has run, also across jumps and for any stores of another processor; APM 2 §7.6.1 promises that for one aligned store, between jumps, and for code out of reach. Its own store also ends old code above it in the aligned 8 bytes.
  - On AMD a load that follows patched code sees the stores made before the patch, against APM 2 §7.1.1.
  - After a taken branch, call or return, Intel runs what the processor wrote, but for non-temporal stores, even a value that was already there. This holds through any linear address, though SDM 3A §14.6 asks to serialize if the addresses differ (37). Intel does the same after the other uses of `jump`, such as SYSENTER and user interrupts, after an instruction that switches tasks (not tested in a way that could fail), and if a far transfer faults after its target was checked.

### System registers

- **A22.** Reads of MSRs and of the clock change nothing else, and happen in program order (against SDM 2 RDMSRLIST, 3A §13.12.3, APM 2 §16.11.2 and 3 RDTSC), with two exceptions. A read of the clock may pass instructions that read neither (28), and one of the task or processor priority a MOV to CR8 (N59).
  - AMD's registers that set and clear the counters' status can be read and take any value (against APM 2 §13.2.1).
  - † No race shows an order of a write to the APIC or CR8 and later accesses that the machine lacks (26). On Zen 4 and 5 a load may pass such a write; MFENCE stops it, and LFENCE does not.
- **A23.** A write to the time-stamp counter sets all 64 bits and affects one logical processor, and TSC_ADJUST follows SDM 3B §20.17.3 on both vendors (28; the APM describes neither sharing nor TSC_ADJUST).
- **A25.** † A run starts with no tracing or sampling to memory (as by `perf`) and no report of a full buffer, forced aborts not overridden, INIT not redirected, SVM not disabled without its lock, which INIT would undo, MPX off, and on Intel the upper half of CR3 clear under 32-bit paging.
  - After INIT on AMD, unless XSS would have read as 0 just before, software writes it before it relies on it or on the size that CPUID derives from it, as Linux does from 5.10.
  - At its starting value, any other register bit whose change is not modelled, or register value that the model would be stuck writing, has no effect beyond what the model and these rows describe. Where such a bit changes CPUID, instructions follow the sizes and options reported, as in A40, and bits that follow CR4 still follow it.
- **A26.** † Encrypted memory:
  - An entry counts here if it is present (in EPT, SDM 3C §31.3.2), was present when a processor cached it, or is a top entry of PAE paging.
  - On AMD no such entry, CR3 or address given to SVM sets the bit for encrypted memory or the address bits given up for it (APM 2 §7.10).
  - But with SME enabled and one key, a nested entry may set those address bits, with or without that bit. It then faults.
  - The table of page owners, which Linux turns on where firmware offers it, is not counted as RAM, nor are the pages that it assigns. On a bare system it refuses nothing, and software writes no register that it locks (APM 2 §15.36).
  - On Intel no such entry, nor CR3, sets the address bits kept for the keys of trust domains, unless the address is guest-physical under EPT (SDM 3A §5.1.4, 3C §28.3 and 35.4.2).

### Start

- **A27.** † What happened before the start and broke a row here or in `GUESTS.md`, or is stuck in the model, later shows only in the start, the configuration, values that the model leaves free, and what devices and stuck code do (not tested). Every system ran such code as it booted. Microcode falls under A45 and register values under A25, and G13 asks more of hosts.
  - No access to RAM under another memory type or key is still pending, and an outdated line that one left in a cache may break this row (SDM 3A §14.12.4, APM 2 §7.8.7, 7.10.6 and 15.34.7).
  - Where Statement above takes caches as empty, every row here and in `GUESTS.md` holds from the start of the move to CR4. From then until the run starts, the processor holds only translations, code and stores that it could in the model, even if the model is stuck on what it ran before or on what others run meanwhile. Only translations and stores were tested, with paging on, after modelled code and mostly on bare processors (36).

The rest of this section is part of the claim and assumes nothing. A system does not show these parts of the start, so a proof covers every value within the bounds (`Chip/Claim`):

- `Walk.dropped`, which is empty unless the walk reached a page, the copies that `Walk.reread` makes under the present registers, and `monitored`;
- in `ReadAhead`, all but the bytes read, where `marked` holds only accessed flags that the processor's walks set since it last began an instruction that always serializes in the model;
- the flags of `Prefetched`, which are clear unless the byte was written after the copy was made, or by a non-temporal store that was buffered then;
- `xrstorInfo`, which is empty or as the model may leave it from the processor's last completed XRSTOR or XRSTORS;
- the pieces, order, kinds and fences of buffered stores, as the model may give them to the instructions that made them;
- how far a clock is behind, back to its processor's last read (28), and while long mode is off the registers that `pagingOffLosesRegisters` frees;
- in `Apic`, `offered`, `nmiSources`, `newErrors`, `doorbell`, `priorityReset`, `priorityMoved` and `priorityRaced`, which needs a requested vector, except on AMD from an INIT that dropped one until a requested or spurious vector is taken;
- under `invlpgbSplits`, `Walk.stale` and `PendingShootdown.expired`, where a walk that an expired shootdown drops at its target (36), other than a top entry of PAE paging, is gone or stale if it was made before the INVLPGB began;
- under `deadlineWriteInterrupts`, `timerEarly`, by which the deadline in `timer` precedes the one shown.

The start also meets the following.

- `cr8` is the priority in force once a MOV to it has arrived.
- A count in `timer` is 1 in its last step and the initial count as it loads or reloads, whatever it reads. A `timer` message is in flight just where `timerPending` is set, to a legal vector that the timer has had.
- `Walk.failures` is empty, `readAhead` is empty without `loadPassesWalk`, and `guestTlb` is empty unless `pastUnknown` is set.
- Devices have nothing buffered or prefetched, and `preemptionTimer` is stopped.

### Platform

- **A28.** † Devices access RAM coherently with the caches. Their other accesses are left out of the run and change nothing that a processor holds, and an interrupt message is a step of its own.
- **A29.** The APIC starts on, at its default address, and has the ID that CPUID reports, in either mode (against APM 2 §16.12 for IDs above FFH). It has the entries for the thermal sensor and the counters.
- **A30.** † A message from another processor reaches a processor in xAPIC mode exactly if it would in x2APIC mode. Logical destinations and IDs above FEH may break this.
- **A31.** † The configuration stays true, and the platform does not reset, suspend or switch off the machine, or mask address bit 20. Port writes can cause each of these, and a shutdown a reset (SDM 3A §7.15, vector 8, and 3B §23.1.1; APM 2 §1.2.4).
- **A32.** † A port read that firmware turns into a wait acts as a read that begins, and that a device answers, when the wait ends (tested only in part). Linux idles this way on AMD; on Intel bit 10 of MSR E2H allows it. No MWAIT runs with a timer, which firmware may allow (bit 31). MWAITX may.
- **A34.** † No machine check occurs.
- **A35.** † Firmware in system management mode acts on RAM as a device does. The interrupt that starts it, its port accesses, and the loads that serve no call are left out of the run.
  - The interrupt, the firmware and RSM leave no other trace. They change no register other than counters that read as anything in the model, and no branch record, pending trap or delay after STI or a load of SS. They end no HLT, cause no exit from a guest and repeat no IN or OUT (SDM 3C §34.3, 34.4.1, 34.10, 34.12 and 34.14, APM 2 §10.3). A call to firmware through a port may break this.

### Hypervisor

- **A37.** † A hypervisor shows only as a device, in features that it disables or emulates, and in CPUID, which may hide it and features that still work (`CpuModel.features`).
  - SVM, SNP and VMX count as working if the chip has them, since it still decodes their instructions. The bus-lock trap also counts as working if the chip has it, unless the hypervisor emulates its absence. The guest runs no other instruction that the hypervisor disables but the chip refuses first.
  - A guest of the guest runs no other hidden instruction whose intercept is set.
  - Left out of the run are the loads that the hypervisor makes for itself, not for a device or service that it provides, and the copies that move a page with its latest bytes.
  - The guest uses nothing that the hypervisor disables with no sign in CPUID or a missing MSR, such as single steps by branch (DEBUGCTL.BTF) under KVM, or a clear CR0.NE under VMX at ENCLU or while an x87 exception is pending.
  - The guest does not call the hypervisor through a port, as VMware and QEMU allow at 5658H and 5659H, even to user code; NetBSD 9 and Linux's mouse driver probe there.
  - The hypervisor does not encrypt its guest, raises no fault of its own and ends no interrupt for the guest. Linux lets KVM do the last two (asynchronous page faults, and ends of interrupts through shared memory).
- **A38.** What it emulates acts as on the chip, or as on one that has the feature.
  - KVM breaks this in corners such as reserved bits of CR0, FMASK and APIC registers, EFER bits 1 to 7 and writes of LMA on AMD, writes to PERF_CTL, SYSCFG or a hidden TSC_ADJUST, short periods of the timer, and banks of machine checks enabled in part.
  - For a guest that hosts guests, KVM also saves a halted guest as active on Intel, and reports RF or the next RIP differently for faults that it raises.
  - KVM 6.8 to 6.18 also saves the address of INT1 itself on AMD, and 6.8 reports a qualification for an EPT misconfiguration.
  - KVM also takes some events early, and may end HLT early. A page fault that KVM raises for an absent or reserved entry drops no cached translation (33).
  - NMIs wait after STI as on the bare chip, also those that the hypervisor passes through (not tested).
  - It leaves RF as the chip would, except that RF may be set when an interrupt, INIT or a guest's timer arrives; KVM may also keep it over an instruction that it skips, which breaks this.
  - An exit to it keeps a pending debug trap, the delay after STI or a load of SS, the upper halves of registers, the record of the last x87 instruction, the hidden parts of null segments and the unused bits of CR0, which chips may lose.
  - A lost value or wrong RF that nothing later uses or stores does not break this row, and the run keeps the value it would have without the exit. A lost trap always breaks it, and a lost delay does if an event arrives during it.
- **A40.** † Instructions follow the sizes and options that it reports (leaves 5, 0AH, 0DH, 14H, 15H, 1CH, 20H, 23H, 80000008H, 8000000AH, 8000001FH and 80000022H), except that linear addresses follow `la57` and physical ones may be wider, which the guest does not use. Bits that name a `Feature` fall under A37. It keeps each virtual processor on cores of one type.
- **A41.** If it, or AMD's table of page owners, refuses an access for a time, this shows only as the RF that A38 allows: nothing, not even the restart, sees that an instruction or delivery stopped part-way, or that it repeated its stores when it restarted (13). Under KVM on Ice Lake, ENTER, PUSHA, a far CALL and an interrupt frame did both; on six Intel parts a gather or scatter stopped part-way.
  - Whenever every processor is stopped, RAM, with the flags in page tables, is as it could be without the refusal, but for that RF. Under KVM on six Intel parts, stores across two pages broke this.

### Stuck user code

- **A42.** † User code that is stuck
  - uses no port or APIC page, ends no level-triggered interrupt and writes no MSR,
  - leaves MPX off and Zen 2's state at bit 9 of XCR0 alone,
  - gets no service from a hypervisor or an enclave,
  - can use only gates that lead to the kernel,
  - meets no task switch, undefined breakpoint, malformed system table or wide target of SENDUIPI (`Icr.wideTarget`),
  - runs only under page tables in write-back RAM,
  - and uses no RAM that is mapped other than write-back, nor a page that is mapped with two types.

  Cached walks count as mappings. A kernel can enforce all but the hypervisor's part. Linux lets any process turn MPX on where the chip has it, and drivers export write-combining RAM. If `Config.ramPage` omits that RAM, the kernel is stuck when it clears or reuses it.
- **A43.** It writes only bytes that it may write, and raises only faults that a modelled instruction could raise in its place.
  - It changes system registers and flags, segments, pending traps, cached translations and state that control registers, MSRs or the mode leave off only as a modelled instruction or fault could (SDM 3A §5.6 and 6.9, APM 2 §5.6).
  - The rest of `UserRegs` may end with any value, except that RIP is one that code could reach and XRSTOR accepts what XSAVE then stores.
  - Events and entries to the kernel act on what it leaves as modelled ones do, and none starts the kernel in a transaction or elided lock, which SDM 1 §17.3.9 leaves open.
  - What it does to memory that is not RAM shows only in what devices and stuck code then do.
  - Loads of the kernel pass its accesses only as they pass modelled ones, and a remote atomic that is still pending acts as a non-temporal store of what lands.

### Errata

- **A44.** Published errata that depend on timing, prediction or power states do not occur. `ERRATA.md` lists some that have no fix.
- **A45.** † Errata with a workaround in firmware or system software do not occur either, such as those that `ERRATA.md` lists. This needs the fixes in microcode, firmware, the kernel or a hypervisor, few of which a program can check. No departure from the model comes from microcode that is older than the vendor's of December 2026, not released by the vendor, or not loaded as it asks, whole and alike on all cores of a stepping (SDM 3A §11.8.5, 4 MSR 7CH).
- **A46.** The parts are sound and run within their ratings: no core is faulty or worn, and memory keeps what was written to it, also under code that aims to disturb it (Rowhammer).
- **A48.** Four more, published for parts that the claim covers, do not occur: a machine check after a page grows (SKX35, BDF21, ICL046), #GP before a code breakpoint (SPR59), a wrong x87 status after a store that exits to a host (HSE115) and #GP on an instruction that was shortened to fit its code segment (AMD 1540). Some errata are modelled only in part, and the rest of what they describe does not occur, such as SKX62, SKX97, SPR97, SPR165, ADL077, and AMD 1275, 1339, 1373 and 1453.
- **A49.** No other defect of the chip shows, unless the model allows it. A defect is behaviour that the vendor does not intend, whatever a manual says. A flag or result that a manual calls undefined is none.

`ERRATA.md` names the lists that we read. The other errata in them are modelled or stuck, or only hang a processor. A defect that only holds a processor up breaks `Fair` but not the claim. Hostile code may aim at any of these rows, so a proof that a sandbox confines it holds only as far as they do.
