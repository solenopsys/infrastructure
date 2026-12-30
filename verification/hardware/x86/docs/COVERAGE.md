# What the model covers

What is modelled, what is stuck, and where the model allows more or less than a manual. Numbers in parentheses are entries of `MEMORY.md`.

## Modelled

- **Modes:** 64-bit, compatibility, protected, virtual-8086 and real (without A20 masking).
- **Memory:** write-back memory, all paging modes, protection keys, address tags (Intel's LAM, AMD's UAI) and address-space separation (LASS).
- **Interrupts:** x2APIC, and Intel's FRED event delivery and user interrupts.
- **User instructions:** through AVX10.2, APX and AMX (with XFD). Bytes that only some processors accept may run or be invalid.
- **System:** control-flow enforcement in every mode, debugging, and the common kernel instructions and MSRs.
- **Virtual machines:** Intel's VMX and AMD's SVM, each with a second page table.

A device is any agent that loads, stores and interrupts. Memory types other than write-back, and device registers in memory, are not modelled.

## Stuck

User code gets stuck only by:

- reaching memory that is not write-back RAM, also through a host's second page table or, where the profile lets it be translated, an unselected lane (SDM 2 VMASKMOV);
- running under a page table that is not in such memory; outside guests, even one that is only cached or is for addresses that are never used (32);
- running code that changed without the synchronization that `MEMORY.md` describes;
- starting a transaction or calling a hypervisor outside the model;
- using Key Locker, MPX, the state that Zen 2 lists at bit 9 of XCR0 or a remote atomic (AADD, AAND, AOR, AXOR), or entering the kernel under FRED on AMD;
- running bytes that may belong to an extension that the model omits (`Decode/Unmodelled`);
- entering a user-mode handler on a shadow stack in long mode, or meeting a segment that only an SVM host can load;
- IRET under CR4.VME in a code segment that an SVM host left short, or SENDUIPI that notifies a wide target (below);
- running while an undefined breakpoint is enabled, or meeting unusual system tables in a few corners of interrupt delivery, call gates, port checks and task switching.

Kernel code also gets stuck by:

- disabling caches (CR0.CD, INVD), in a guest too, starting with CR0.CD still set from power-on, changing memory type ranges (MTRRs), or writing the definition of a power state;
- turning off or moving the APIC, reaching it through memory (xAPIC mode), giving its errors a vector below 16, or sending a message to a wide target other than all ones: from 2000000H on AMD, and on Intel from 7FFFH, or from cluster 7FFH;
- changing the time-stamp counter while a timer deadline is set;
- using enclaves, trust domains, AMD's table of page owners, trusted launch or system management mode;
- under `pagingSwitchNeedsIdentity`, turning paging on or off where the next address changes, or in a guest in the last bytes of a page while the host refuses the next one;
- entering 32-bit paging on Intel with the upper half of CR3 set;
- turning on tracing or sampling to memory, setting their status bits (55 and 62 of MSR 391H), triggers for tracing in DR7, a retired EFER bit (LMSLE, MCOMMIT), or FRED on AMD (Linux from 7.1 and Xen 4.22 turn it on where the chip has it);
- restoring MPX registers that are not zero;
- writing a bit of an MSR or of XCR0 that is not described, enabling state that CPUID lists with no size (PKRU in a Zen 3 guest), or overriding forced aborts of transactions;
- switching tasks under CET on AMD (errata 1226 and 1227);
- switching tasks while the new task's descriptor changes or differs under the new CR3, but for its busy bit;
- a few corners of switching paging, entering a guest and programming the APIC.

Kernel code of a host or its guest also gets stuck by:

- storing to memory that the processor has leased for a guest (`Lease`; Xen edits the list of EPT pointers, and KVM may set a request in a virtual-APIC page just as its guest starts to use it);
- placing a control structure outside RAM or over another, loading a VMCS that reads as launched, or marking a changed part of a VMCB clean;
- entering or leaving a guest, or switching EPT by VMFUNC, without a flush that `GUESTS.md` asks for;
- on a processor that tried to enter a guest before the run began (`Virt.pastUnknown`):
  - resuming that guest by VMRESUME,
  - entering a guest under EPT before INVEPT of all contexts,
  - or entering any guest on AMD before writing VM_HSAVE_PA or without TLB control 1 at the first VMRUN

  (KVM on Intel repeats this flush on a running host; Xen, and KVM on AMD from Linux 6.12, do these steps once, when they load);
- giving a guest encryption, sub-page permissions or a virtual APIC timer.

On Intel, also by:

- entering a guest with a control in `VmxControl.checkedOnly` (such as PASID translation, HLAT and tracing by guest-physical address) or in neither it nor `VmxControl.modelled`, or with a reserved control that went unchecked or is clear though its default is 1;
- entering one with a TPR below the threshold in shutdown, an MSR list above the recommended length, a CS that is unusable or 64-bit data, an EFER field that the last exit left at odds with the guest's mode, a step held after MOV SS while instructions are not stepped, an event left over from a transaction or an enclave, or a wait after an enclave;
- using the APIC-access page as an EPT table, or without EPT as a page table, or setting reserved bits in a pointer to a posted-interrupt descriptor;
- in a guest, a locked write that goes to the virtual-APIC page while bus locks exit or trap, or pointing an entry, with no flush, at a page table whose address is too wide for EPT (`GuestTlb.marksBeyond`);
- a WRMSRLIST write to the virtual APIC that exits afterwards;
- INVVPID by address in a host without PAE, which may leave a 2 MiB page on Sapphire to Granite Rapids.

On AMD, also by:

- entering a guest that fails `Vmcb.runnable` (such as caches off, an ASID out of range, an odd CS, or paged real mode with page faults not intercepted), has reserved bits in the controls of its VMCB or contradictions in it (`oddVmcb`), or intercepts SMI on a bare processor before firmware has locked it, or while a load of SS holds back a debug trap;
- VMRUN with virtual counters or sampling, with a bit that the APM reserves in the word of the VMCB that turns on nested paging, on a processor with FRED, or with nested paging where CPUID gives guest-physical addresses a width above the physical one or below the reach of the host's tables (`Vmcb.plainGuestWidth`);
- VMLOAD of a TR or LDTR whose type expands down, or under `oddVmcb` of any wrong type;
- locking or disabling SVM, or running its instructions or INVLPGB with an ASID under a hypervisor while it is off;
- injecting a software interrupt on a processor that does not save the next RIP;
- using AVIC's page other than as APM 2 §16.3.2 asks and kernels do, or reserved values in its tables;
- in a guest, clearing EFER.SVME, writing a scaled time-stamp counter on a processor with TSC_ADJUST, faulting after a bus lock that the host counts, exchanging with AVIC's page while bus locks are counted or trapped, or under `oddAvic` meeting odd values or a debug trap at an AVIC exit.

## Looser than a manual

Allowing more is safe for the claim, but may block a proof. `GUESTS.md` has the list for virtual machines.

Memory accesses:

- Zen 5 may split and repeat accesses more than a halved data path needs (2, 5).
- A scatter lane above a fault may be stored twice (9).
- A scan may load past its end, up to its count, and a scan or a cut copy may trap on a watched byte there. A cut copy or fill may mark pages dirty as far (11).
- The copies of ENTER or a call gate may pass pushes they overlap (13).
- A non-temporal store may pass an older store to other bytes, also of its own line. Its processor may read it while it is buffered (14, 15).
- Torn non-temporal stores may be single bytes (15).
- MOVNTDQA on an unmeasured AMD chip may load any value (17).
- A repeated copy near the point where addresses wrap may count as mapped twice (40).
- An MWAIT that watches memory leaves MONITOR armed, as does a switch of tasks on AMD. Only a write that entry 42 counts is sure to end the wait.

Paging, code and system tables:

- Only some MSR writes serialize. One to EFER or PAT, and IRET to a task, change paging before they do (23).
- AMD faults may use stale upper entries. Faults need not drop anything unless they are raised (33). A page fault that no lookup gave, as at ENCLU, need not drop anything.
- Under `controlsKeepTlb` and `keysKeepTlb`, or a hypervisor, only the invalidations that both manuals promise are made (36). On AMD MOV to CR3 in compatibility mode may keep translations if bit 63 of its register is set (against APM 1 3.4.5).
- The top entries of PAE paging are loaded in any order. Intel's may be read again at any time, and TLBSYNC need not wait for other processors' non-temporal stores (36).
- Under `patchUndefined` any code that another changed may be stuck until the processor serializes (38).
- A halted processor may still walk and mark the tables that it holds (32).
- A descriptor may change between its read and its mark (39). SENDUIPI reads its table entry in bytes, in any order.

System registers:

- Counters (on bare Intel parts mostly within their width), and MSRs that are not described or not held by the platform, read as anything. A chip with two kinds of core, or one of AMD's, may have counters that CPUID does not list, and under a hypervisor on AMD RDPMC may always fault.
- Any access may fault to an MSR that is not described, or to most of those for branch records, tracing, sampling, power limits and cache partitions (`MsrRule.inert`). So may a write to a machine-check register, unless it clears a status or enables a bank, a change to an optional bit (Xen and the BSDs set some without a handler), and XRSTORS of trace, branch or power state.
- Two reads of the time-stamp counter on one processor may be equal (28).
- Enabling AVX-512 state on AMD may clear bits 256 to 511 of any of the first 16 vector registers.
- Leaving long mode may lose R16 to R31 if XCR0 enables them (against APX 3.1.4.1.2).

Interrupts and faults:

- An interrupt from an external controller such as the 8259 arrives with its vector, also while software disables the APIC or masks LINT0 (against SDM 3A 13.4.7.2 and APM 2 16.3.1), and cannot be withdrawn.
- Interrupts of different kinds, such as NMI and INIT, may be taken in any order; only `Fair` ranks them. ICR reads as any value of its defined bits. An interrupt that a disabled APIC sends itself may come twice.
- In every profile the APIC timer may fire between the new vector, mask and mode of one write to its entry. Under `lastCountFree` a count of 1 reads as 0, 2 or any negative value, and a write to the divisor may wrap it. On AMD a count at its initial value may read one more, so all ones may read 0. If deadline mode exists, an initial count of 0 reads as anything.
- A pending virtual interrupt need not fault on an unmeasured chip of either vendor.
- Under `nmiAfterSti` a pending NMI ends the delay after STI for other interrupts too.
- INIT either ends a shutdown inside an NMI handler (AMD's rule) or is dropped (Intel's). It may mask user interrupts and drop their requests and vector. It may clear the CET registers, on Intel also the base for SWAPGS (against SDM 3A 12.1) and on AMD also XSS.
- With user interrupts on, a double fault, a #GP marked external or a page fault on the user posted-interrupt descriptor may keep RF. So may any other fault but #DB in 64-bit user code while an unmasked one is pending. A faulting XSAVES may turn notifications off, and one that skips their state may leave them on.
- CFCMOV with a false condition may skip its single step in every profile (APX 4.2.8). Under `kernelBranchStepFree` INTO counts as a branch even if it is not taken. A stepped MSR write that flips DEBUGCTL.BTF may trap or not.
- An instruction that faults part-way may lose the data breakpoints that its finished part hit.
- With AMD's tags on, the top bits of CR2 are free for an access across 2⁵⁶, and under `faultTagFree` for every address. A page fault on the bitmap of URDMSR may be #GP.
- A switch to a 16-bit task may load FS and GS again. Under `taskEffectsFree` or a hypervisor, a switch into a stepped task may trap at once, on Intel only after a load of SS or over INT when branches are stepped. Under CET a fault on a segment of a new task may count as one from the kernel on the shadow stack.
- Under FRED, shadow-stack pushes may pass LASS with the old AC flag.
- Under `faultClearsRf` faults may save RF as 0 with no task switch, such as any #GP, or #AC outside long mode. In every profile a fault in a new task may save RF as that task loaded it, and one during a delivery may keep RF while CR0.TS is set outside long mode.
- A task switch need not check the level of a data segment and may clear the upper half of CR3. Its trap may set bit 11 of DR6, losing a reported bus lock. An IRET to the selector in TR may fault and leave any values in the registers and CR3. Under `taskEffectsFree` or a hypervisor the switch takes the looser manual on both vendors: it may save CR3 and LDTR, a jump may clear NT, and a return from above level 0 may clear VM.
- RF is free when an MSR-list instruction stops part-way. A shutdown may set it.
- An event frame may fault at a tagged address.

Single instructions:

- Both vendors take the looser manual for the length of UD0 and UD1.
- PF is free after BSF and BSR, and CF after TPAUSE and UMWAIT, even if the deadline has passed.
- Outside 64-bit mode a near CALL to a bad target may pop the shadow stack (against SDM 2 CALL).
- Any MMX instruction may ignore CR0.NE, as SSSE3 does.
- An approximation that was not measured is any fixed function within the error bound. It need not be monotonic, nor be Intel's reference function for VRCP14 and VRSQRT14. Outside the domain of an x87 function it is any value.
- On AMD an x87 function may be off by 1.5 units unless it rounds to nearest, and the domain of FYL2XP1 is that of APM 1 6.4.5, which is smaller than that of APM 5.

## Narrower than a manual

Here the model follows what processors do, or a manual, though a manual allows or states something else, and no profile adds the manual's reading. Cases where a choice adds it are not listed, nor are misprints. Cases may be missing, and each is a bug in this list or in the model. The rows are summaries, and the definitions may allow more in corners. They are not assumptions: if a covered processor does what the model has no run for, the claim is false of it, unless an assumption covers the case or the model is stuck.

### Encodings

- **N1.** A reserved bit of an immediate, or VEX.L on a scalar instruction, is ignored or, as printed, invalid, and does nothing else (SDM 2 ADDSS calls the second unpredictable).
- **N2.** A prefix that an instruction does not use acts as on the vendor's chips, which mostly ignore it (SDM 2A 2.1.1 calls it unpredictable). F2 repeats MOVS, STOS, LODS, INS and OUTS as F3 does (APM 3 1.2.6 is silent). On AMD F3 turns LOOPNE into LOOPE and F2 does the reverse. Its 16-bit MOVSXD reads 4 bytes (APM 3 says only that 16 bits are copied).
- **N3.** The last prefix of a group wins, but LOCK does not displace F2 or F3, nor they LOCK. In 64-bit code CS, DS, ES and SS displace nothing, though they may with AMD's address tags on. REX before another prefix does not bar VEX, EVEX or REX2 (the last not run). LOCK is invalid on a form of ADD and the like that only reads memory (SDM 2 LOCK says it may be).
- **N4.** Outside 64-bit mode bit 3 of VEX.vvvv is ignored where it names a register, and so is W where it would widen a general register or its memory form, except in AMD's VEX forms of VPEXTRD and VPINSRD. Where vvvv names none, the bit is checked, but for `clwbUnderVex` and `vzeroupperField` (SDM 2A Table 2-41 against 2.3.5.6).
- **N5.** EVEX.L'L of 3 on a scalar form with EVEX.b clear is invalid, and so is EVEX.R on a mask target.
- **N6.** VBLENDVPS and VBLENDVPD reject VEX.W (the exception list of APM 4 BLENDVPS against its opcode table). VZEROUPPER and VZEROALL ignore it (their tables against their lists).
- **N7.** AMD uses Intel's opcodes where APM 3 and 4 print others: MOVDIRI, MOVDIR64B, VP2INTERSECT and some FP16 instructions (the last not run on a processor). XBEGIN, XABORT and XEND need RTM, also where CPUID says that it always aborts (SDM 2 against 1 21.3; not run); a part has it if the opcodes decode, listed or not. Under bit 0 of MSR 10FH XBEGIN aborts at once, where SDM 4 does not say when.
- **N8.** AMD runs SALC outside 64-bit mode, and the x87 aliases of SDM 3B 25.18.9 (reserved in APM 3 A.1.3), but not `8F /4` as POP (against APM 3 1.9.1; run only on registers). On both vendors each reserved byte of an XSAVE area outside the x87 fields gets a fixed value or is left alone, as on the chips run, except in trace, branch and power state. The MXCSR_MASK that a save writes is FFFFH, with bit 17 if the chip has AMD's misaligned mode (SDM 1 11.6.6 lets it vary).

### Approximations and x87

- **N9.** An approximate value, and C1 after an x87 function, is a fixed function of its inputs on each processor. What an x87 function does outside its domain may still vary. FSIN reports underflow (SDM 1 Table C-2 against 2 FSIN and APM 5), and FPTAN of a NaN pushes the NaN (against both manuals).
- **N10.** A transcendental x87 result is inexact unless it or the only operand is zero or infinite. Its error counts in units of a full significand even if it is denormal.
- **N11.** On AMD it is off by less than one unit when rounded to nearest (APM 1 6.4.5.1 allows a whole unit), and angles are reduced with Intel's 66 bits of π (it names no exception for large angles).
- **N12.** On Intel a logarithm with a factor is within 1.85 units in the other rounding modes (SDM 1 8.3.10 is silent).
- **N13.** Of two x87 NaNs that differ only in sign the positive one is the result (undefined in APM 1 Table 6-7; the SDM is silent; nine chips agree).
- **N14.** FWAIT keeps the x87 condition codes (undefined in both manuals).
- **N15.** FCMOV keeps C1 unless the stack underflows, FCOMI reports denormals, and FPREM of a NaN clears C2 (no text found for the last). FCMOV into an empty ST(0) underflows, whatever the condition (against SDM 1 8.5.1.1). FCOMI keeps C0, C2 and C3 (SDM 2 against 1 Table 8-1). FPREM of a NaN or an invalid operand clears C1 and keeps C0 and C3, and FST or FSTP to a register or to 80 bits raises only stack faults (both against APM 5).
- **N16.** x87 control instructions wait for pending exceptions unless named FN (FNOP waits). FENI, FDISI and FSETPM do not wait (SDM 3B 25.18.9 against 1 8.7.1), but raise #NM under CR0.EM or TS (3A 2.5 against 3B 25.18.9).
- **N17.** EMMS resets the top of the stack, and tags after MMX code follow the contents. A conversion to or from an MMX register resets top and tags before it faults on an unmasked SIMD exception (against SDM 3A 7.5 and APM 2 8.1.3). FSTENV and FXSAVE keep the tags (SDM 2 against 3A 15.2.1).
- **N18.** A partial remainder keeps the low three bits of the quotient (SDM 3B 25.18.7.4 against the pseudocode of SDM 2 FPREM).
- **N19.** FXRSTOR always loads the pointers. A restore computes ES and B from the flags and masks (against the pseudocode of SDM 2 FLDENV).
- **N20.** FSTENV and FSAVE in the 8086 modes add 16 times the selector to each pointer (both manuals show offsets). Virtual-8086 mode saves and restores in the real-mode layout of the operand size (against SDM 1 8.1.8 and 8.1.10).
- **N21.** On Intel a 64-bit restore cuts the x87 instruction pointer to the width of an address (SDM 3A 4.5.3 against SDM 1 8.1.8).

### Vector instructions

- **N22.** Text comparison matches a substring that is empty, or (against APM 4 1.5.2) cut off by the end of the register.
- **N23.** DPPS and DPPD report exceptions stage by stage over the whole vector, not for each product or sum (against their pages in both manuals), but AMD may add one half first.
- **N24.** A 128-bit unpack reads all 16 bytes of its memory operand, except the SSE forms on low halves (against SDM 2 UNPCKHPS and UNPCKLPS).
- **N25.** A gather or scatter that faults has done the lanes below the fault (APM 4 1.3.3 lets them wait).
- **N26.** Gathers, scatters and VPMASKMOV are not checked for alignment (against their pages and 3.2.2 in APM 4), nor are VMASKMOVPS, VMASKMOVPD, masked-off scalars or Intel's masked expands and compresses. Nor is any operand that a fault-suppressing mask leaves untouched, but for `idleMoveAligned`. A broadcast element that is read is checked (against SDM 2A Table 2-52). MOVNTDQA ignores AMD's misaligned mode.
- **N27.** No denormal exception comes from VCVTPH2PS or a denormal over zero, and no invalid one from zero times infinity plus a quiet NaN.
- **N28.** HADD takes the lower NaN. AMD's FMA picks NaNs as SDM 1 14.5.2 says.
- **N29.** VREDUCE reports no inexact rounding step, and under DAZ VRNDSCALE reports none, VFIXUPIMM and VSCALEF keep the sign and VFPCLASS sees zero.
- **N30.** AMD's FP16 instructions treat denormals and exceptions as Intel's do, apart from quirks and choices (not run on a processor). Apart from those, all its AVX-512 and AVX-NE-CONVERT instructions act as Intel's do, whatever APM 1 and 4 print (the last not run). On both vendors FP16 results ignore flush-to-zero (against SDM 1 10.2.3.3 and 2 VSCALEFSH).
- **N31.** A scalar FMA keeps the rest of the low 128 bits, and a 256-bit VPBROADCAST clears the bits above (against APM 4). EVEX VPSRAV counts with the whole lane (against the pseudocode of SDM 2).
- **N32.** MOVDQ2Q needs CR4.OSFXSR (APM 5 does not list it), and VTESTPS and VTESTPD clear SF, AF and PF (APM 4 gives no rule).
- **N33.** A cleared tile stays clear while XFD disables tile data (against SDM 1 19.2). A tile move that stops between rows saves RF set.

### Operands and faults

- **N34.** Of the faults that one instruction could raise, the model mostly fixes the one that chips raise: within one access #GP or #SS for its start before #AC before #PF, most operands in a fixed order, and, in 64-bit mode without AMD's address tags, #GP for a non-canonical address under an SS prefix (SDM 3A 7.9 and APM 2 8.5 give no order; against SDM 3A 4.5.1).
  - A stack's descriptor is read before its RPL is checked (against SDM 2 INT n), and a valid instruction that is too long faults before the #UD or #NM for disabled state other than APX.
- **N35.** BOUND allows nothing past its upper bound (against the description in SDM 2 BOUND).
- **N36.** BZHI past the width keeps every bit (against APM 3 and the description in SDM 2), and POP RSP leaves the value popped (against APM 3). DAS sets CF as SDM 2 says (against APM 3). POP to memory uses the new RSP (against APM 3), BSF and BSR of zero keep their destination on AMD too (APM 3 against 1 3.3.8), and LAHF writes all of AH (SDM 2 against 1 7.3.13.2). Intel's AAA and AAS carry into AH (the pseudocode in SDM 2 against the description), and AMD's near branches obey 66 (APM 3 against 1 3.7.9).
- **N37.** A 32-bit shift by zero clears the upper half on AMD too, and CMPXCHG subtracts its operand from the accumulator (no text found in the APM). A rotate by zero keeps OF (the flags in SDM 2 RCL against its pseudocode), and a CMPXCHG8B that succeeds keeps the upper halves (against APM 3 B.2).
- **N38.** The second part of a far pointer, table register, pair of bounds or 80-bit number has its own address, which wraps at the address size without a limit fault.
- **N39.** Each masked lane or separate part of an operand loses its address tag separately (SDM 3A 4.4 is silent; run only on Zen 4 and 5).
- **N40.** ENTER moves the stack pointer at the width of the stack (against SDM 2 ENTER), and so does LEAVE (against APM 3). ENTER writes the frame pointer at its operand size, and checks the whole slot at the new top, also for alignment, and marks its page dirty (against or beyond SDM 2 ENTER).
- **N41.** A near CALL through memory reads its target before it pushes, though the manuals give no order (8; partly run). So does a far one (against SDM 2 CALL; run as a race, with no check that the test could show the other order). A 16-bit relative JMP is cut before the limit check (against SDM 2 JMP).
  - On Intel the reads that A3 names keep the machine's order beyond what `loadsReorder`, `accessesReorder` and `systemChecksReorder` free (against SDM 3A 11.2.3.1). So do XRSTOR's fields after the first words of its header on both vendors, and the shadow stack after the frame of UIRET and ERETS.
  - A VMX guest lacks the orders of `readingAhead`, and a word that `readingAhead` read is not read again.
- **N42.** MOVDIR64B needs an aligned linear address (SDM 2 names only the offset). CLWB may name an execute-only code segment (SDM 2 says so only of CLFLUSH and CLFLUSHOPT).
- **N43.** SGDT and SIDT check the alignment of limit and base apart (against SDM 3A Table 7-7), and store 32 bits of the base at 16-bit size.

### Debug traps

- **N44.** A single-step trap follows SYSRET exactly if TF is set at its end, unless only branches are stepped or a load of SS held one back (APM 2 13.1.4, against SDM 3B 20.3.1.4). The same holds for SYSCALL, and none follows INT1 unless the task changes (against 20.3.1.4, which exempts neither).
- **N45.** A data breakpoint or single step held by a load of SS does not trap again once a debug exception or INT1 has been delivered, unless the delivery comes near watched bytes (SDM 3B 20.3.1.2 does not name INT1 and the APM is silent). An MWAIT that puts it off again under `waitSkipsDebug` does not wait (run on Zen 3).
- **N46.** A single step of a repeated string instruction does at most one element, except before a fault under `repProbesTarget`, and INS and OUTS after a load of SS (SDM 3B 20.3.1.1 and APM 2 Table 13-2 allow a trap between elements, and neither requires it).

### Segments and tasks

- **N47.** A far CALL from narrower code into 64-bit code at the same level pushes with the upper half of RSP kept or clear (undefined in APM 1 3.1.2.4).
  - A far RET to an outer level does not check the parameters that it skips (against SDM 2 RET), and raises #SS if the slots of SS and ESP are past the limit (against SDM 3A 6.8.6).
  - A 16-bit return that loads a 32-bit stack clears the upper half of ESP (SDM 3B 25.31.4 against 24.4.2).
  - On AMD a return that loads only SP keeps that half from before the pops, not after (against APM 3 RET and IRET; no run tells them apart).
- **N48.** On Intel loading a null selector clears the base (SDM 2 MOV is silent), but a return to an outer level keeps it. On AMD the load clears the base, or may keep it unless CPUID promises otherwise (undefined then in APM 2 4.5.1).
  - A segment made null in protected mode stays unusable when real mode loads it again (against APM 2 4.5.3 for FS and GS; not run on Zen 1 and 2).
  - In long mode too a far RET to an outer level clears the RPL of an unusable null selector (against SDM 2 RET).
- **N49.** Outside task switches a descriptor is marked accessed before any later fault of the same instruction, except when virtual-8086 mode is left for a wrong level. A handler's is marked before the frame is pushed (against SDM 2 INT n, at the same level or from virtual-8086 mode).
- **N50.** Without CR4.CET a new 32-bit task needs a limit of 67H, and the fault for a busy task names that task (against SDM 3A Table 10-1). INT n checks the level of a task gate (against APM 2 12.3.2). For CALL, JMP and gates a task selector that is null, local or past the table raises #GP, and so does a wrong type if nothing else is wrong (against SDM 3A Table 7-6).
- **N51.** In virtual-8086 mode INTO and BOUND ignore IOPL (against the exception list of SDM 2 INT n), and with IOPL 3 a 32-bit IRET, and INT n through a gate, keep VIF unless the task changes (against APM 2 8.10). So do INT3 and INTO at any IOPL, and under CR4.PVI a 32-bit POPF or IRET at level 3.
  - POPF does not fault on VIP alone, and in protected mode it and IRET within a task load IF only as IOPL allows (against APM 2 Table 8-12).
  - In virtual-8086 mode BOUND also ignores the level of its gate, and INT n refused by IOPL gives error code 0 (against the list and the description of SDM 2 INT n).
  - Where the page of POPF in SDM 2 disagrees with itself, Table 4-20 holds.
- **N52.** In real mode the limit and type that a segment kept are checked, also a limit past FFFFH (against SDM 3B 23.1.1), the type except for code in CS and reads of code. Passing the limit of SS raises #SS, apart from N34, N38 and repeated strings. Code runs at the size CS kept (SDM 3A 12.9.2 and APM 2 4.1 say only that they are kept). Virtual-8086 mode raises #SS likewise (in both modes against SDM 2 2.5, LEAVE and PUSHA, which give #GP).

### Control-flow enforcement

- **N53.** Shadow stacks work without paging (APM 3 2.5.3 against APM 2 18.1.1).
- **N54.** Where APM 3 CALL, INT, IRET, RET and SYSCALL disagree or are silent about frames, tokens and pointers, the model follows the SDM. #CP is contributory (APM 2 Table 8-2, against 8-3).
- **N55.** A task's token names its own address (SDM 3A Table 10-1 against 10.3). On Intel with CR4.CET a new task needs 32 bits and a limit of 6BH (SDM 3A 10.3 against its table).
- **N56.** XSAVES stores the shadow stacks of levels 0, 1 and 2 in order (SDM 1 13.5.9; APM 2 18.13 contradicts itself).
- **N57.** A missing ENDBR comes before #UD and #NM (SDM 1 18.3.7.2 against 3A 7.9). The legacy map applies after any transfer (Table 18-1 against 18.3.6) and to five-level addresses (18.3.6 against 18.3.6.1). Branch tracking has run only on Sapphire, Emerald and Granite Rapids.

### The APIC

Outside a virtual machine it was run on six Intel families and Zen 3 to 5.

- **N58.** NMI, ExtINT (not run) and startup signals may carry any vector, and an error is recorded in the step that causes it, where the first since the register was written requests its interrupt (SDM 3A 13.5.3 says neither). An illegal vector from the timer, or for a disabled APIC, may record an error; its interrupt counts as a device's. So does that of a message refused on AMD, unless it is recorded as it is sent (APM 2 16.4.6).
- **N59.** A raised priority masks at once (SDM 3A 13.8.6 says so only of CR8), so a spurious interrupt needs one that was being signalled when the write masked it or, on AMD, when INIT dropped it.
  - CR8 is the upper half of the APIC's priority register, also while software disables the APIC, except under `initKeepsCr8` and `tprReadPassesCr8` (against SDM 3A 13.8.6.1; APM 2 8.5.2 does not promise it).
  - Under `tprReadPassesCr8`, the priority register and PPR read as anything from a MOV to CR8 until the register is written, INIT, or an instruction that the model serializes (23), run in the kernel.
  - AMD may skip a write of the value that CR8 shows.
- **N60.** A lowest-priority command faults or reaches at most one processor, a destination or the sender (reserved in SDM 3A 13.12.9 and APM 2 16.13; run on Skylake and Zen 3 to 5, and to the sender alone on five more Intel families). One whose short destination is called invalid faults, or reaches no one, the sender or, if it names all, all others or both, and records no error for NMI, INIT or startup, but for AMD's refusals (SDM 3A 13.6.1, APM 2 16.5). Intel compares at least 15 bits of a target, or 11 of a cluster's number (SDM 3A 13.12.1.3 and 13.12.10.1 leave the width open).

### AVX10.2

It has not been run on a processor. Where its specification contradicts itself or is silent, each processor follows one of two readings (`Config/ChipResult`) or the model chooses:

- **N61.** Outside those readings, a BF16 instruction treats NaNs, infinities and denormals as its single-precision version does with both denormal switches set (against the pseudocode of 7.7), and VRNDSCALEBF16 rounds to nearest. So does VSCALEFBF16 (7.16 is silent).
- **N62.** In a conversion to FP8 a bias sits below the last place of the result (5.1 against part of 9.3). Bits of the source below the bias are ignored, so in HF8 a bias of 255 need not round away from zero, nor one of 127 to nearest (against the examples in 9.3.2).
- **N63.** VCVT2PS2PHX rounds as VCVTPS2PHX does (against parts of 5.1). It faults as 9.2.5 says, or as 9.2.2 says under `vcvt2ps2phxReadsAll` and `vcvt2ps2phxNeverFaults`. A saturating conversion to integers differs from the plain one only in the value it gives when invalid (against parts of 5.3). VCOMXSH and conversions of FP16 to 8-bit integers ignore DAZ (8 and 12 are silent).
- **N64.** VMINMAX reports every signaling NaN, except in BF16, which reports nothing. A BF16 result that is still tiny when rounded to 8 bits is flushed, even if rounding it as a denormal gives a normal number. One that is not is kept, except under `bf16FlushesEarly`.

### APX

It has not been run on a processor.

- **N65.** EVEX.U clear on a register form is invalid (3.1.2.3 also calls unused bits ignored).
- **N66.** A shift by zero still writes its new destination, and REX2.B4 turns opcode 90 into an exchange.
- **N67.** EVEX forms of BMI and CMPccXADD need no AVX-512 state. EVEX CRC32 needs SSE4.2 (4.2.11 against 6.18), and SETZU clears all 56 upper bits (8.4.3 against 8.4.2).

### Other extensions, barely or not run on a processor

- **N68.** The registers for user interrupts exist with CPUID leaf 7 EDX bit 5 (SDM 3A 9.2 against SDM 4 Table 2-2), and changing CR4.UINTR keeps their state.
- **N69.** RDMSRLIST and WRMSRLIST read ahead only whole entries that RCX selects, in order, and ignore segment and address-size prefixes.
- **N70.** Tiles have today's limits, whatever CPUID leaf 1DH or 1EH says, and TCMMRLFP16PS flips the sign of a NaN.
- **N71.** In AMX-AVX512, TILEMOVROW has the exception classes of TCVTROWD2PS, which its ISE page swaps. EVEX forms of the AVX-VNNI-INT8 instructions need AVX10.2 or AVX10_V1_AUX (the opcode tables of APM 3 and 4 against the text of APM 4).

### Kernel code

Run on chips of both vendors, the indented points only in part:

- **N72.** INVPCID runs in real mode and raises #GP in virtual-8086 mode (against APM 3 INVPCID). SLDT needs only 2-byte alignment (against SDM 3A Table 7-7), and so does STR.
  - In compatibility mode INVPCID takes a PCID under CR4.PCIDE, and LSL skips the type in the second half of a descriptor (against their pages in SDM 2).
  - SYSCALL clears the RPL of CS (APM 3 against 2 6.1.1).
  - Without CR4.OSXSAVE, XSETBV raises #UD, not #GP, in virtual-8086 mode (against both manuals).
- **N73.** Far calls to code, and frames of gates in long mode, pad selectors with zeros (SDM 2A CALL gives no value). The 8086 modes fault on the page of the vector before they push (against SDM 2A INT n).
- **N74.** In long mode an interrupt or trap gate to narrower code raises #GP that names the code segment (against SDM 3A 7.14.1 and APM 2 4.8.4), even if it is absent.
  - There a 16-bit gate names its vector (against 7.14.1), and a target that is not canonical names nothing (against APM 2 Table 8-6). A gate with a dedicated stack keeps SS within a level (against SDM 3A 7.14.5).
  - In any mode, reading a vector past the table raises #GP first (against SDM 3B 25.26.3), and IRET and far RET raise #SS that names an absent stack segment (against their fault lists in SDM 2).
  - On AMD too a fault on the gate or code segment of a hardware exception is marked as external (against APM 2 8.4.1), and outside long mode an interrupt names a full inner stack (APM 3 INT against 2 Table 8-5).
- **N75.** The offset of the redirection map of virtual-8086 mode wraps at 4 GB (no text found).
- **N76.** While long mode lasts, narrower code leaves R8 to R15 and ZMM16 to ZMM31 alone, but for AMD's SYSCALL (SDM 1 3.4.1.1 names only the first).
  - Outside 64-bit code XSAVE and XRSTOR skip ZMM16 to ZMM31 (APM 2 11.5.10 skips only their upper halves).
  - A compacted restore that resets the SSE registers resets MXCSR on AMD too (against APM 2 11.5.9), and XSAVEC, XSAVES and XGETBV count SSE state as in use while MXCSR is not 1F80H (against APM 4 XRSTOR). A compacted restore that asks for AVX but not SSE state keeps MXCSR (against 11.5.9).
- **N77.** A walk sets accessed flags from the top table down (no text found). A 32- or 64-bit IRET loads RF (against APM 3 IRET), except under `v86IretClearsRf`.
  - AMD may raise #GP for a bad top entry of PAE paging only on the writes to control registers where Intel may (against APM 3 MOV CRn; run only in guests).

Run in part, or not at all:

- **N78.** INT3 saves RF clear, and so does an instruction other than INT1 that switches tasks (against APM 2 3.1.6). So do INTO and INT n (the last against APM 3 INT).
  - INIT unblocks NMI (against SDM 3A 7.7.2), and on AMD waits for the trap of a task switch and, where a host intercepts INIT, of a single step (against APM 2 8.5).
  - After INIT, EDX holds all of CPUID leaf 1 EAX (SDM 3A Table 12-1 leaves the low byte open), the limit of the IDT is FFFFH (that table against 3B 23.1.4), and a fixed interrupt that arrives before the startup signal is dropped (APM 2 16.3.1 against 16.5; SDM 3A 11.4.2 bars devices from sending one).
- **N79.** A task switch faults on the descriptors of the new task's segments only after it has saved the old task (against SDM 3A 10.3).
- **N80.** A double fault changes no register beyond what its faults and any delivery change (undefined in SDM 3A 7.15). Code between a change of mode and the next jump runs normally (against SDM 3A 12.9.1 and APM 2 14.6.1).
