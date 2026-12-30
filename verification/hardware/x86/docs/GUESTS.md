# Virtual machines

This extends `CLAIM.md` and `COVERAGE.md` to code that starts virtual machines under the model. For the model running as a guest of a hypervisor outside it, see A37 to A41 in `CLAIM.md`. Numbers in parentheses are entries of `MEMORY.md`.

Modelled are EPT and nested paging, VPID and ASID, the virtual APIC, posted interrupts, AVIC, dirty logging, shadow VMCS, VMFUNC and #VE (`VmxControl.modelled`, `Virt/Svm/Check`). IOMMUs (VT-d, AMD-Vi) and device memory are not. SEV, TDX and system management mode are stuck (`COVERAGE.md`).

The claim ends for the whole machine when a guest is stuck, even in user code, and a guest can always bring that about, for example by running code that changed without synchronizing (37, 38). No intercept catches that, nor remote atomics, the hidden FMA4 of Zen 1 or an instruction that the APM lacks, such as WRMSRNS. So it does not support proofs that a host confines an untrusted guest. No theorem is specific to guests.

The choices for virtual machines are the groups of `Config/Choice` from "Virtual machines" on, and `Chip/Standing` says which chips show each. This file names those that software relies on. In the comments of `Virt`, "usually" means without the choice. KVM is that of Linux 6.12 and 7.0, which run on the model, and of 7.2, which we read. Xen is 4.17, which we read. NVMM is NetBSD's hypervisor and bhyve FreeBSD's. The only test of this part here is `../../x86-examples/kvm`; kvm-unit-tests also ran on the model, edited, and some checks fail.

## Assumptions

These hold at both levels of evidence. Under a hypervisor outside the model, which emulates VMX and SVM, they are part of A38. Numbers have gaps.

- **G1.** Beyond the accesses that the manuals describe, a processor reads and writes an active VMCS, and the other memory it leases for guests, only between instructions or in those for virtual machines, and not under its host's user code (SDM 3C §27.11 sets no such limit). What an SMI may save there (§34.14.1) is seen only within these limits.
- **G2.** A VMRUN that flushes translations waits for older stores, as does such a VMX exit unless the host uses PAE paging. An exit on AMD serializes.
  - On AMD any that waits reads the top entries of PAE paging only after older stores have landed. Intel may load them as MOV to CR3 does (23; SDM 3C §30.5.4), so a profile must keep `entryKeepsBuffer` for a PAE guest, and an exit to a PAE host need not wait (`pdptesPassStores`).
  - VMRUN orders older non-temporal stores before the guest's stores (APM 2 §15.25.8).
  - Other entries and exits need not wait (`entryKeepsBuffer`, `exitKeepsBuffer`), nor need a VMX entry that fails. All but an exit on AMD may keep prefetched code (`guestSwitchKeepsPrefetch`).
- **G3.** Changing a paging mode or the second table's controls across an entry or exit without a flush is stuck. Turning EPT's flags off needs none. A guest's use of an APIC page is stuck after a change of `Vmcb.xAvic`, the page's address or its backing page under one ASID with no whole flush of the second table. A host that turns a guest's paging on flushes, even if another guest with the same VPID or ASID has since changed a control.
- **G4.** Every processor of a vendor behaves as the table below says, though we saw some rows on only one of its chips. Many AMD rows rest on under ten cases.
- **G5.** INIT in an SVM guest restores the host's PAT and SPEC_CTRL (seen on Zen 3 to 5). Recording instruction bytes for an exit has no effect on a device. Ports that a host passes to a guest belong to devices.
- **G6.** Apart from skips that the SDM allows, those in the table below and those under a choice, a VM entry makes every check in SDM 3C §29.2 and 29.3.1, which say that later processors may drop some.
- **G7.** On Intel:
  - No address given to VMX sets the bits kept for the keys of trust domains (TDX; SDM 3C §29.2.1 and 35.4.2), and no processor is in SMX operation or under a monitor for system management mode.
  - A VM entry that fails reads no device through an address in the VMCS.
  - Where SDM 3C §29 only says canonical, the host's RIP must suit the paging mode it will run in, and other addresses the widest mode.
  - Bit 7 of the EPT pointer, bit 11 of the pending debug exceptions and bits 61 and 62 of CR3 are accepted where their features exist. An exit loads those bits of CR3, as KVM needs (against §30.5.1).
  - INVEPT ignores the upper half of its operand.
  - The preemption timer runs while MWAIT waits with a hint for C0 or C1.
- **G8.** On AMD:
  - Dirty logging (PML) follows the APM and has not run on a chip. It logs every page it marks dirty.
  - AVIC looks for an interrupt only at VMRUN, a doorbell, a delivery and writes to TPR, EOI, ICR, SELF IPI or CR8. HLT under the idle intercept may read IRR too (`heldEventNotIdle`).
  - As KVM assumes, AVIC keeps nothing of its tables from one IPI to the next, reads IsRunning after setting IRR, and changes IRR atomically. A store to TPR, EOI or the low half of ICR in its page, or one that exits, acts once it has landed. Its requests, and the next instruction, come after all older stores. Other accesses to its registers, WRMSR among them, need not wait. Its steps for different targets may interleave (`accessesReorder`).
  - A guest's time-stamp counter is exact at ratio 1. At other ratios it is the product with the ratio, rounded down, or ahead of that by at most the whole part of the ratio plus 8. So it may step back, as on Zen 3 and 5 at very small ratios. The real counter has not wrapped since it was last written, as chips scale the carry too (APM 2 §15.30.5).
  - A processor without TLBSYNC ignores its intercept (not measured).
  - For the IDs of the mode in use, the host fills AVIC's tables as APM 2 §15.29.5 asks, though the last index may name a later, invalid entry.
  - With x2AVIC a doorbell takes 12 bits. Only guests under AVIC notice one.
  - A width for guest-physical addresses in CPUID, as KVM reports to its guests, reserves no bits in a guest's tables.
  - Without the field for the next instruction (nRIP), an injected #BP or #OF returns to the guest's RIP, as KVM assumes.
  - After a VMLOAD of FS, GS, LDTR or TR with attributes that no other instruction loads, the host replaces them before it clears EFER.SVME or runs at level 1 or 2.
  - An exit drops a debug trap that is due or held back. A task switch that marks a task busy does not count towards the bus-lock threshold (neither measured).
  - A VMRUN that refuses and still saves state writes only the fields that an exit saves, and replaces the cached copy (inferred from APM 2 §15.5.1 and 15.6; no chip has saved).
- **G9.** On Intel the table of posted-interrupt descriptors is read when it is used, and the virtual-APIC page, except PPR, is current while the guest runs, as KVM assumes. Posted requests are taken 32 at a time, and an IPI sent through the APIC-access page reads the table once its command has landed and posts after all older stores.
- **G11.** A startup signal (SIPI) to a VMX guest that waits for one is lost only to a later INIT or startup signal.
- **G12.** A read of a control structure, as by VMLOAD or under a port or MSR map, keeps its order among the loads of other instructions. In a guest on AMD, except for virtual VMLOAD and VMSAVE, it may pass a page walk as loads do (34), also where this text says that the structure is read when used. In a host, a load crosses such a read only to miss flags.
- **G13.** From the last power-up or RESET of all processors, not INIT, to the start of a claim (`Chip/Claim`), software did nothing that the profile lets be stuck as `controlBlock`, such as storing to an active VMCS or leaving VMX operation with one not cleared.
  - What a processor remembers of guests from before the start, other than active structures, copies of VMCBs and translations made without a second table, is gone after INVEPT of all contexts, or on AMD after a write to VM_HSAVE_PA and TLB control 1 (seen on Zen 3 to 5 for the save area and the last entry of a nested table, and on Intel for EPT entries). Until then an Intel guest without EPT sees none of what these steps would drop.
  - The start files each translation of a guest under the mode and APIC page in which it was made.
- **G14.** An instruction time-out (notify VM exit) strikes only between instructions or where the host could refuse an access, and not before the time allowed has passed since an instruction was last done.
  - It may strike from the second exception or restart on, as in a long string instruction, and an endless chain that never lets a handler fetch is sure to time out. Other slow instructions and deliveries may too (`instructionTimesOut`).
  - If it loses the guest, only the saved guest fields and the general registers are lost, and an entry that then fails its checks is stuck (not seen).
- **G15.** A walk of the second table is ordered against older stores as a walk of the first is (34, 35; seen on Intel). A write that marks an entry under `refusingEntryMarked` does not complete.

What we take from chips for guests, where the manuals are silent or say otherwise. "Intel" is one chip of each family from Skylake to Granite Rapids:

| Topic | Behaviour | Seen at least on |
|---|---|---|
| Flushes | A flush by address drops every piece of a large page (for INVLPGB and 4 MiB pages, see 36) | Intel, Zen 4 |
| | Turning paging on drops what was cached without it | Intel, Zen 4 |
| | INVLPGA for a guest without a second table reaches every context and global pages | Zen 4 |
| | INVLPGB without an ASID reaches guests | Zen 4 |
| | CR4.PCIDE, SMEP, SMAP and PKE, changed in a VMCB, act without a flush | Zen 4 |
| Nested faults | A fault does not recur once the tables allow the access | Intel, Zen 4 |
| | After a guest turns paging on or off, a refused fetch exits, even where linear and physical addresses differ | Intel, Zen 3 to 5 |
| | An address too wide for the second table is not present (but see `COVERAGE.md` for a guest's table) | Granite Rapids, Zen 4 |
| | Nested protection keys are ignored | Zen 4 |
| | The execute trap (GMET) and shadow-stack checks (SSS) lift the need for the nested user bit, for data too (APM 2 §15.25.13 and 14 name only code and shadow stacks) | Zen 3, Zen 4 |
| | Bit 63 of a nested entry is reserved while the host has NXE clear (against §15.25.7) | Zen 3, Zen 4 |
| Events | An injected software interrupt does not count as a branch when only branches are stepped | Intel; two cases on AMD |
| SVM | The port and MSR maps are read when used | Zen 4 |
| | A code segment in SS sizes the stack by its D bit, and a 64-bit frame takes all of nRIP | Zen 3 to 5 |
| | An injected fault other than #TS pushes RF set, and an injected software interrupt acts as INT | Zen 4 |
| | An instruction pointer beyond the limit of CS faults before a pending event (seen for virtual events and a breakpoint) | Zen 3 to 5 |
| | An interrupt shadow outlasts a delivery that exits | Zen 4 |
| | VMRUN and exits are not recorded as branches | Zen 4 |
| | ET and unused bits of CR0 count as changes for the selective intercept | Zen 3, Zen 4 |
| | Bases and MSR addresses from a VMCB are sign-extended at the widest paging mode, but those of ES, CS, SS and DS are cut to 32 bits (Table B-2, against §15.5.1) | Zen 4 |
| | Exits and VMSAVE save the S bit of data segments as it was loaded (§15.5.1 does not list it as observed) | Zen 3 to 5 |
| | The guest's interrupt shadow delays the exit for an interrupt | Zen 3, Zen 4 |
| | NMIs stay blocked over VMRUN, exits and an intercepted IRET | Zen 3, Zen 4 |
| | VMRUN and exits end the watch of MONITOR, and a clear GIF holds virtual events back | Zen 3 to 5 |
| | A virtual NMI ignores the blocking of physical ones | Zen 4, Zen 5 |
| | In write-back memory, marking a descriptor accessed, or busy under LTR, does not count towards the bus-lock threshold, nor does a lock whose page faults | Zen 5 |
| | An exit for a fault after part of an instruction's work saves RF as the instruction found it | Zen 3 to 5 |
| AVIC | An incomplete IPI exits after the instruction, V_TPR or a clear GIF holds back delivery, a level interrupt stays in service at EOI, and a doorbell ends MWAIT | Zen 4, Zen 5 |
| | A VMRUN that refuses writes to the page only if the event to inject was wrong | Zen 4, Zen 5; not tried with bad addresses |
| | MOV to CR8 writes one byte of TPR and four bits of V_TPR | Zen 4, Zen 5 |
| | The nested entry of its page gives permissions and is marked as usual; page tables are not redirected | Zen 4 |
| VMX | VMRESUME may skip only checks that the state left by the last exit already fails, and that of the virtual TPR (against SDM 3C §29.2 and 29.3.1) | Intel |
| | Paging controls that the host changes in the VMCS, other than those of G3, act without INVVPID | Intel |
| | The check of a pending single step reads BTF from the register if the entry does not load DEBUGCTL (against §29.3.1.5) | Intel |
| | HLT with a trap due shows as halted, and the trap ends the halt | Intel |
| | STI and MOV SS delay the exit for INIT as they do other exits | Intel |
| | An entry to 32-bit or 16-bit code accepts a shadow-stack pointer above 4 GiB (§29.3.1.4, against §29.3.2.3) | Sapphire Rapids and later |
| | An IRET that faults reports that it unblocked NMIs even if it accessed no memory (against §30.2.3) | Intel |
| | A return to an outer level clears the selector of any unusable segment | Intel |
| | The return address of an injected software event has 32 bits in compatibility mode | Intel |
| | VMWRITE faults on its memory operand before it refuses the field (against the order in chapter 33) | Intel |
| | An absent page that is then mapped to the APIC-access page needs no flush (against §32.4.5) | Intel |

## Not run on chips, or little

- Hosts on Zen 1 and 2.
- On Intel: FRED, addresses in #VE, paging switches in guests without EPT, and 32-bit hosts.
- On AMD: AVIC on Zen 3, random guests under AVIC, and processors without decode assists. Most kinds of doubtful state at VMRUN have under 20 cases. The flushes in the table above were mostly judged by counts of outcomes.

## Beyond the manuals

- On Intel the preemption timer ends early, as if its value were converted to ticks of the crystal clock (CPUID 15H) with 16 bits of fraction and cut to 32 bits (compare Intel erratum EMR158). We assume that no Intel processor ends it earlier, and that it loses at most one part in 2^15 where CPUID gives no ratio.
- From Sapphire Rapids on, an exit on the APIC-access page reports a user interrupt's access as an instruction's (against SDM 3C Table 30-6).
- On Intel, an instruction that wrote a register on the APIC-access page may read it back with no exit (against SDM 3C §32.4.2).
- On Intel, setting a flag in one guest table may fault on another that is read-only.
- On Zen 4, with read-only guest tables allowed (ROGPT), a guest table that is only read is marked dirty.

## Open results that software relies on

The manuals leave these open, ask software for more, or have errata against them. A profile with the choice allows other results, or is stuck; each line says what holds without it. A proof about software that relies on a line needs a profile without the choice. The software is named in parentheses where we know of one.

Both vendors:

- `exitLosesUpperHalves`: an exit from 32-bit or 16-bit code keeps the upper halves of registers, except under `upperRspDropped`, and a VMX entry to such code loads or clears that of RSP (KVM).
- `switchLosesRegisters`: R8 to R15 and the vector registers from 8 on outlast a guest or host that is outside long mode, but for a failed task switch (KVM, when it emulates system management mode).
- `doubleFaultFrameFree`: an exit for #DF saves the CS and RIP of the instruction that faulted.

Intel:

- `vmxReportsFree`: undefined bits in exit qualifications and event fields are clear, an exit for a bus lock sets bit 26 of its reason, and top paging entries (PDPTEs) are saved as loaded (KVM, kvm-unit-tests). In an EPT violation bit 6 is as with mode-based execution, and bits 9 to 11 stay free.
- `vmxOptionsReportFree`: the same for exits on a full log or a time-out. A failed access to a shadow VMCS notes its error there.
- `failedEntryLoads`: an entry that fails its checks loads nothing (kvm-unit-tests).
- `idleExitFieldsFree`: an exit clears some information fields that it does not use (`idleField`), but for error codes under a hypervisor, and keeps the guest-physical address. It reports a length below 16: the instruction's, if it raises a fault of `Exception.tellsLength`, or EPT or the APIC-access page refuses its access or the event that it asks for, or that event times out, which is not measured.
- `exitAddressNarrow`: an exit from compatibility mode reports the whole address (KVM with shadow paging).
- `listsRefusePastApic`: the lists of MSRs to load and store may name 900H to FFFH (Xen).
- `timerOfOneStalls`: a preemption timer of 1 expires (KVM; against Intel erratum SPR61).
- `timerFollowsCounter`: writes to the time-stamp counter do not move the preemption timer (against SDM 3C §28.5.1).
- `exitDropsHeldStep`: an exit after MOV SS saves the delayed single step (KVM).
- `injectedIntSteps`: a software interrupt injected after MOV SS drops a pending single step, as the instruction does without `heldStepTraps` (SDM 3C §29.7.3 asks for the same treatment).
- `parkedInitKept`: an INIT sent to a guest that waits for its start is dropped (KVM).
- `apicPageMissed`: guests with different VPIDs on one EPT root may differ in their APIC mode without a flush (KVM).
- `virtualPprInPage`: under virtual-interrupt delivery, only an exit writes PPR to the page, and RDMSR of PPR clears EDX (against SDM 3C §32.1.3 and §32.5).
- `notificationHidesRequest`: the next virtual interrupt is recognized at once after a virtual notification of user interrupts (beyond SDM 3C §32.2.3).
- `instructionTimesOut`: only exceptions and restarts time out (G14), so a guest makes progress even if the time allowed is 0 (KVM).
- `timeoutLosesGuest`, `timeoutLosesEvent`: an instruction time-out saves the guest and the event being delivered (KVM).

AMD, what an exit reports:

- `svmReportsFree` (KVM, Xen, bhyve, kvm-unit-tests):
  - It clears undefined and reserved information, but reports a code for #TS.
  - It copies an injected event, and does not mark the first fault that would escalate as external.
  - It saves only R, L and D of CS, and all attributes of other segments.
  - It records 15 instruction bytes if it can, and saves whole a branch record that VMRUN loaded with seven equal top bits.
  - A nested fault on a guest's table does not report the SSS mark (against APM 2 §15.25.6).
- `absentEntryUnmarked`: an absent or reserved last nested entry still reports its SSS mark.
- `invpcidReportFree`: INVPCID reports its address and type (KVM).
- `debugAliasResolved`: DR4 and DR5 are numbered as written (kvm-unit-tests).
- `nestedFetchMarked`: a nested fault is marked as a fetch only if the host's tables can forbid code.
- `trappedFetchLooksUser`: under GMET or SSS a nested fault on a kernel fetch or shadow-stack access has the user bit clear (kvm-unit-tests; against AMD errata 1218 and 1244). Zen 3 sets the bit.
- `exitSetsRf`, `taskExitSetsRf`, `int1ExitKeepsRf`: an exit saves RF as it was, or clear for INT1. Zen 3 shows the first.
- `debugExitKeepsControls`: an exit for #DB clears the branch controls of DEBUGCTL.
- `shutdownLosesGuest`: an exit for a shutdown saves the guest like any other exit.
- `nullSegmentSavedFree`: a null segment is saved as it was, without its attributes, or cleared.

AMD, entering and running a guest:

- `svmEffectsFree`:
  - VMRUN refuses bits 63 to 52 of the nested root or, outside long mode too, of CR3, most EFER bits that the processor lacks, and vectors 28 and 29.
  - It accepts exceptions foreign to the mode, and a user shadow stack in virtual-8086 mode.
  - Unless it delivers an event, it clears the upper half of RSP if code and stack have 32 bits.
  - An injected #TS pushes RF clear, and an exit resets DR7.
  - With a filter count of zero every PAUSE exits, whatever the threshold.
- `refusedVmrunSaves`: a VMRUN that refuses leaves the guest's state in the VMCB alone (KVM).
- `refusedVmrunLoadsFree`: a VMRUN that refuses has loaded the guest's CR2 if only the event to inject was wrong, and keeps the mode.
- `refusedVmrunKeepsCopy`: a VMRUN that refuses replaces the older cached copy of the VMCB, as any exit does.
- `spareCleanBitsCount`: undefined clean bits are ignored, so fields that have no bit are always loaded (Xen).
- `wideV86Code`: CS.D selects 32-bit code in virtual-8086 mode.
- `iretHostNmisFree`: an IRET that unmasks virtual NMIs leaves physical ones blocked, unless it enters another task or virtual-8086 mode. Any other IRET unblocks them (KVM).
- `heldEventNotIdle`: HLT exits as idle unless a virtual event would end the halt (against APM 2 §15.9). Under a clear GIF or a trap that is due, it may do either.
- `wholeSaveArea`: VMRUN leaves the fields of VMSAVE in the save area alone (KVM).
- `controlsNeedFlush`, `writeProtectNeedsFlush`: a host may change paging controls other than those of G3 without the flush that APM 2 §15.16 asks for. They act as on a bare machine, but drop no translation (KVM, Xen). TLB control 7 does not count as that flush.
- `apicPageIgnoresAsid`: under AVIC, a processor needs no flush between two virtual processors of a guest with different ASIDs (KVM).
- `avicFree` (KVM):
  - AVIC writes the low byte of PPR at entry. After that it uses its own copy, and writes PPR when the copy changes.
  - A write to TPR, CR8 or EOI weighs the request seen at the last look, not IRR, and withdraws no offer. Of these, only EOI reads ISR.
  - It delivers the interrupt it found earlier, shows it in V_IRQ, and honours the VINTR intercept.
  - It ignores the enable bit, and leaves TMR and ICR alone.
  - It faults on writes to read-only MSRs. An exit after WRMSR saves the interrupt shadow and RF from before it.
- `oddAvic`: a debug trap due at an AVIC exit is lost (KVM, when it steps a guest), and reserved values act as `Virt/Svm/Avic` says.
- `scaledAdjustFree`: a guest reads TSC_ADJUST, taken as unsigned, times the ratio, with halves rounded up.
- `ipiIndexCountsCluster`: with x2AVIC, an incomplete logical IPI reports the target's place in its cluster plus a quarter of the cluster's number, rounded down. Zen 5 reports the target's number.

## What a proof about KVM must still assume

A proof about KVM must assume at least these.

- On AMD: no `invlpgaSparesNested`, before Linux 7.2. Only Zen 4 and 5 settle all the other rows marked (KVM).
- On Intel: none of the three choices for time-outs and no `timerOfOneStalls`, and under `manual` no `exitKeepsBuffer`. It must also assume that INVVPID by address drops a 4 MiB page under EPT (36). A host with PAE paging also needs its exits to wait, which no profile can state (G2).
- Guests may need `withCurrentCode`.
- With `allow_smaller_maxphyaddr` on Intel: the guest's own entry gets no accessed or dirty flag before EPT refuses its page.
- A guest that chooses or writes the structures of a VMCS can make its host stuck.
- KVM is stuck if it sets bit 55 or 62 of the counters' status for a guest (MSR 391H).
- It is also stuck where `COVERAGE.md` says: a request set in a virtual-APIC page in use, SMI intercepted on a bare processor before firmware locks it, and guests entered before the run began.
- KVM's host is Linux, which no valid profile lets be proved correct (`CLAIM.md`).

A proof that the host regains control by an interrupt, or takes one that stays pending over an exit, needs a stronger premise than `Fair`. On AMD `Fair` is enough, with no bound, for a guest that does not halt, wait or shut down, if #DB and #AC exit: another processor unmaps all its memory and flushes the second table with INVLPGB, where CPUID offers that.

## Looser than a manual

- MSRs for branch records, samples and traces may be refused in a list, as by RDMSR and WRMSR (KVM and Xen list them).
- The first count of the preemption timer may come at any time within its period.
- Under a hypervisor outside the model, a blocked NMI or an interrupt in a shadow may exit, and on Intel either may come before the exit for an open window.
- The free entries of the dirty log hold anything until an exit counts them.
- Stack and system instructions and deliveries may exit on the APIC-access page (`apicExitsOptional`), and with `flagsBeforeStore` so may unlocked updates. ENTER's check of the new top, and the delivery of a fault that follows a write there, may do so in every profile. So may a locked instruction, and an exit for a write other than a plain store may report a bus lock. Both were seen only for locks on a page that is not write-back.
- A guest may pair an old lookup in one table with a new one in the other.
- VMRUN may refuse an injected interrupt with vector 29, and reserved bits of DBGEXTNCTL. A write to VM_HSAVE_PA may fault for a page outside RAM (against APM 2 §15.30.4).
- An exit may clear the VMCB fields at 110H and 118H. If it swaps branch records on a processor without the LBR stack, it may write any word from 698H on but SPEC_CTRL; Zen 3 writes up to 6DFH.
- On AMD the second table's dirty flag may be set without the write.
- On Intel a notification of user interrupts that was not injected need not cause a monitor-trap exit (Granite Rapids gives none). A virtual one may clear bytes B0H to B7H of the virtual-APIC page. If one meets a breakpoint, a halted guest may stay halted until the trap. Both are seen from Sapphire Rapids on.
- A guest that passes from 32-bit to 64-bit code may keep the upper half of RSP.
- On AMD a masked virtual interrupt, or under V_INTR_MASKING a masked real one, need not end an MWAIT that asks to wake on masked interrupts.
- On AMD virtual NMIs may stay masked after an IRET into a task with the trap bit.
- On AMD an INIT that is not intercepted may end the guest before its stores have landed (`exitKeepsBuffer`), and in every profile before a single-step trap.
- On Intel a guest's page fault drops entries under the current EPT root only (against SDM 3C §31.4.3.1).
- INVLPGA need not reach a guest with a second table (`invlpgaSparesNested`), nor a partial INVLPGB that table.
- On AMD a nested fault inside a task switch that is not intercepted may leave the task half loaded or its registers lost, as Zen 4 does once segments load. KVM intercepts task switches. The exit may come before the check of the new task's limit, as on Zen 3 to 5 (against APM 2 §15.14.1).
- On Intel a processor that keeps posting interrupts can hide the host's vectors below the notification vector. Under `Fair` only the preemption timer is sure to end the guest, if MWAIT, #DB, #AC and writes to the time-stamp counter exit.
- Under FRED an exit in the delay after STI may save it and a pending step in any pair, if they disagree.
- On Intel an exit saves any limit and rights for an unusable segment, as SDM 3C §30.3.2 allows. Chips mostly keep those that the entry loaded, as kvm-unit-tests expects.
- On Intel from counter version 4 on, bit 3 of a saved PERF_GLOBAL_CTRL is free if the processor has TSX_FORCE_ABORT; before that, the whole value may be saved as 0.
- Under `virtualPprInPage`, PPR in the virtual-APIC page holds anything until the exit.
- On Intel an exit saves any defined bits of the controls for tracing and branch records, and an entry after VMCLEAR may refuse optional ones that CPUID does not promise.
- While EFER.SVME is set, a return to an outer level may leave a null or unreadable segment as it is. This holds in hosts too.
- On Intel breakpoint bits that an entry loads without a trap may show in any later debug exception.
- INS to the APIC-access page may read its port twice.
- A VMX abort on leaving long mode may report bad top paging entries.
- An EPT violation may report a write as a read too if the instruction depends on memory or a port to reach it, or has read the place before.
