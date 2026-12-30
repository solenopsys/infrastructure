# Errata that are left out

## With a workaround

Microcode, firmware or the kernel can avoid these published bugs (A45 of `CLAIM.md`). In the model a kernel may use the instructions involved, or leave clear a bit named below, with no ill effect, so a proof about a kernel does not cover chips that lack the fix. Those marked † are published with no condition on timing.

| Erratum | Parts | What goes wrong | A kernel's workaround |
|---|---|---|---|
| HSE29 | Haswell, Broadwell | with EPT, a spurious fault or wrong translation after MOV to CR3 or VMFUNC | |
| HSE60 | Haswell | wrong execution or spurious faults after a write to the virtual APIC | |
| BDF63 | Broadwell | #VE leaves cached translations, and may hang | |
| HSE105 † | Haswell, Broadwell | IRET from a nested task does not serialize | MFENCE first |
| HSD16 | Haswell, Broadwell | a timer interrupt arrives after the timer reads as idle | a divisor above 1 |
| HSD49, HSD86 † | Haswell | a faulting gather misses a double fault or reports a wrong address | |
| HSD34, HSD42 † | Haswell | a gather that faults or exits loses elements or clears the upper half | |
| HSD88 † | Haswell | an injected event uses the wrong stack size | |
| HSD108 | Haswell | a wrong translation after an access to the virtual-APIC page | |
| HSD112 | Haswell | a wrong x87 data pointer is saved | |
| HSD153 † | Haswell | #GP on setting the bit that disables turbo | |
| HSE119 † | Haswell, Broadwell | a deadline written after IA32_TSC_ADJUST fires at the wrong time | |
| BDF41 † | Broadwell | an elided lock reads its old value | transactions off |
| SKX83 | Skylake | wrong values in wide vector registers | |
| SKX102 | Skylake, Cascade Lake | branches that cross a cache line misbehave | |
| SKX103 | Skylake, Cascade Lake | x87, AVX or division misbehaves | |
| SKX106 | Skylake, Cascade Lake | unexpected page faults in a guest | |
| CLX57 † | Cascade Lake | a machine check in REP MOVS names the wrong instruction | |
| CLX61 | Cascade Lake | WBINVD or INVD hangs a machine with several sockets | |
| CLX62 | Cascade Lake | a spurious code breakpoint while the sibling thread flushes predictions | |
| CLX75 | Cascade, Ice, Alder and Raptor Lake | a branch goes to the wrong address | |
| ICX152 | Ice Lake | MASKMOVQ or MASKMOVDQU misbehaves on a frame mapped at two page sizes | INVLPG after each change |
| ICX164 † | Ice Lake-SP | the timer may not follow settings written after its initial count | write the count last |
| ICL040 | client Ice Lake | both threads of a core hang | |
| ICL053 | client Ice Lake | REP MOVSB misbehaves in a segment that is not flat | |
| ICL061 | client Ice Lake | code misbehaves under CR0.TS or CR0.EM | |
| ICL064 | client Ice Lake | the time-stamp counter jumps | |
| ICL065 | client Ice Lake | moves between registers misbehave | |
| ICL066 | client Ice Lake | a wrong stack pointer after REP MOVSB | |
| ICL077 | client Ice Lake | wrong vector registers if XSAVE or VZEROALL closely follows SYSENTER | ten other instructions first |
| ADL057 | Alder and Raptor Lake; Sapphire, Emerald and Granite Rapids | the time-stamp counter is behind after deep sleep | |
| ADL063 † | Alder and Raptor Lake | INVLPG keeps a global page cached under another PCID | INVPCID of everything, or no PCIDs |
| ADL064 | Alder and Raptor Lake | a load misses another processor's latest store | |
| ADL076 | Alder and Raptor Lake | a load across two lines returns wrong data | |
| ADL083 | Alder and Raptor Lake; Sapphire, Emerald and Granite Rapids | wrong result of REP SCASB or CMPSB on bytes being written | |
| CVE-2023-23583 | parts of 2023 and before, from Ice Lake | REP MOVSB with redundant prefixes misbehaves | |
| SPR7 † | Ice Lake-SP, Sapphire and Emerald Rapids | spurious #GP if enclave memory lies above 128 TB | |
| SPR119 † | Sapphire Rapids | the upper half of a guest's shadow IA32_SPEC_CTRL is lost | |
| SPR141 | Alder and Raptor Lake; Sapphire and Emerald Rapids | an exit after MOV to CR8 reports an event in delivery | |
| GNR99 † | Granite Rapids, Sierra Forest | IRET in compatibility mode frees a busy shadow-stack token | |
| SRF52 | Sierra Forest | wrong data while other cores enter deep sleep | |
| none | Haswell to Kaby Lake | the deadline timer is unreliable | another timer mode, on old microcode |
| none | Zen 1 and 2 at least | code in the last page of the lower half misbehaves | the page stays unmapped |
| none | Zen 1 | virtual-8086 extensions misbehave | extensions off, on old microcode |
| 1021 | Zen 1 | a load gets stale data from an older store | bit 13 of MSR C0011029H |
| 1033 | Zen 1 | a locked instruction hangs the machine | bit 4 of MSR C0011020H |
| 1049 | Zen 1 | FCMOV misbehaves | bit 4 of MSR C0011028H |
| 1091 | Zen 1 | a load across two pages gets stale data | bit 34 of MSR C001102DH |
| 1095 | Zen 1 | reads out of order in a locked operation, with two threads a core | bit 57 of MSR C0011020H |
| 1183 † | Zen 2 | a second INIT hangs the processor | |
| 1386 † | Zen 2 and 3; Zen 1 by Linux | XSAVES skips cleared XMM registers | XSAVEC |
| 1417 | Zen 2 | a masked load faults | |
| 1468 | Zen 2 | a wrong stack pointer | |
| CVE-2023-20593 | Zen 2 | vector registers show another thread's values | bit 9 of MSR C0011029H, on old microcode |
| CVE-2025-54518 | Zen 2 | the cache of decoded instructions runs wrong ones | bit 33 of MSR C001102EH |
| 1718 | Zen 5 | a translation survives INVLPGB and TLBSYNC | a second TLBSYNC, unless CPUID 80000021H EAX bit 4 is set |
| 1235 | Zen 2; Zen 1 by Linux | AVIC loses an interrupt until the guest runs again | IsRunning kept clear |
| 1454 | Zen 4 | a machine check in a virtual VMLOAD or VMSAVE | intercept both |
| 1485 | Zen 4 | wrong code is fetched after an untaken branch | bit 5 of MSR C001102EH |
| 1514 † | Zen 4 | MOVLPS clears its upper half before a MOVHPS to the register 16 away | bit 56 of MSR C0011029H |
| 1566 † | Zen 5 | a wrong stack pointer after ADD or SUB | |
| 1567 † | Zen 5 | REP CMPSB or SCASB loses its state | |
| 1617 | Zen 5 | the TLB keeps an entry from a store that never happened | |
| 1621 | Zen 5 | spurious fault on a newly mapped page | |
| 1625 | Zen 5 | a faulting floating-point load hangs the processor | |

Linux does not set the bits for 1021, 1033, 1049, 1091, 1095 and 1514.

## Without one

These depend on timing or power states (A44), and the vendors publish no fix. The same holds of SKX82, CLX67, CLX72, ADL015, SPR9, SPR57, 1154 and 1349, which only unusual code meets.

| Erratum | Parts | What goes wrong |
|---|---|---|
| CLX11 | Cascade Lake | wrong values in wide vector registers |
| SKX109 | Skylake, Cascade Lake | direct branches misbehave |
| SKX100 | Skylake, Cascade Lake; Xen adds older parts | an interrupt of the priority in service is taken after deep sleep |
| SKX114 | Skylake | an interrupt is lost on leaving deep sleep |
| GNRD17 | Granite Rapids-D | the time-stamp counter is behind after deep sleep |

## Sources

Numbers are from Intel's specification updates and AMD's revision guides. Where Intel lists one bug for several parts, a row gives one part's number.

- **Intel:** 330785-011 (HSE), 328899-037 (HSD), 333811-005 (BDF), 336065-017 (SKX, of October 2020), 338848-028 (CLX), 637780-026 (ICX), 341079-021 (ICL), 682436-038 (ADL), 740518-029 (RPL), 772415-022 (SPR), 793902-023 (EMR), 820922-020 (SRF), 835486-016 (GNR) and 843306-003 (GNRD). We also read the list for mobile Broadwell (to 2015), and two choices cite Comet Lake's.
- **AMD:** 56323 1.03 (Zen 2), 56683 1.08 (Zen 3), 57095 and 57926 1.05 (Zen 4), 58251 and 58730 1.30 (Zen 5).
- **Software:** we have not read the guide for Zen 1. Its rows are from illumos, NetBSD, Linux and VirtualBox, may be incomplete and may lack a †. The rows for 1718, AMD's two CVEs and the unreliable timer are from Linux, as is 1096 in `Virt/Svm/Event`, and that for the last page is from Linux and FreeBSD. The CVE numbers are the vendors'.
