# Where x86 departs from TSO

This note lists ways in which Intel's or AMD's processors may behave differently from plain x86-TSO on ordinary memory. The last column of the summary names what covers each entry in the machine: a `Choice`, a fixed rule, an assumption, or a stuck state. `CLAIM.md` lists where the machine is stronger than an entry, and `COVERAGE.md` most places where it is looser.

`../README.md` has the manuals, the papers and a glossary.

## Plain x86-TSO

The machine of Sewell et al. (CACM 2010) has one memory and one first-in first-out store buffer per logical processor.

- A store joins its processor's buffer, and the oldest entry may move to memory at any time.
- A load looks in its processor's buffer first, newest entry first, and reads memory if nothing there matches.
- MFENCE waits for an empty buffer.
- A locked instruction runs with no other processor reading or writing memory, and ends with an empty buffer.

So two things differ from simple interleaving: a load may pass an older store to another address, and a processor reads its own buffered stores before others can. The paper limits itself to aligned accesses of one size on write-back (ordinary cached) memory, with no faults, non-temporal stores, code modification or page-table changes. We narrow that further to integer instructions with at most one load followed by one store, and no string instructions. Inside this scope both manuals agree with TSO (SDM 3A §11.2.2–11.2.3, APM 2 §7.2), except possibly for entries 7 and 31.

## Conventions

- **Union** is the weakest behaviour: anything either manual allows, or either vendor's chips were seen to do, less what `CLAIM.md` assumes. The machine may be weaker still.
- **Ring 3** says whether user code can cause it. *Observable* means it shows only when a kernel acts.
- **Machine** says how the model treats the entry, where the union does not. **Hardware** is what chips showed.
- To *drain* is to empty the store buffer. A *serializing* instruction finishes all older instructions and drains before the next instruction is fetched.
- A *non-temporal* store bypasses the cache through a write-combining buffer. *Fast strings* are the optimized REP MOVS and REP STOS (block copy and fill), which the kernel enables. VEX and EVEX are the AVX and AVX-512 encodings.
- In examples, memory starts at zero, `‖` separates processors, and a *line* is 64 bytes. **MP** is a reader `r1 = y; r2 = x` with outcome `r1 = 1, r2 = 0`. **SB** is `x = 1; F; r1 = y ‖ y = 1; F; r2 = x` with outcome `r1 = r2 = 0`, where `F` is the instruction in question.
- An entry with no **Hardware** line may have shown on chips, never shown (such as 7, 16 and 17) or not been tested (30, and 20 but for CLZERO).

## Summary

† marks a case that the vendor's profile allows (or treats as stuck) although its manual does not clearly admit it. In the table, a choice marked (I) is in Intel's profile only, (A) in AMD's only, and any other in both. `Config/Choice` has the choices that are not about memory, and `GUESTS.md` those for guests.

| # | What can happen | Intel's manual | AMD's manual | Ring 3 | In the machine |
|---|---|---|---|---|---|
| | **A. One access may not be one event** | | | | |
| 1 | A misaligned or wide access is seen half done | not for 2/4/8 B inside a line, or 16 B aligned moves | not inside an aligned 8 B, or any aligned 16 B † (Zen 1 does) | yes | `tearInLine` (A), `tearAligned16` |
| 2 | Its pieces land in any order | yes | not stated † | yes | `tearUnpromised`, `tearInsideLine`, `storeTearsMidLine`, `loadsReorder`, `storesReorder` |
| 3 | A vector lane or string element tears | lanes unpromised; string elements atomic in a line | lanes unpromised; elements unclear | yes | `tearUnpromised`, `tearInsideWord`, `tearIntoBytes`, `stringElementTears` (A), `gatherElementTears` |
| 4 | A load mixes buffered and memory bytes | not stated † | yes | yes | `partialForwarding` |
| 5 | One operand is loaded twice | broadcast, gather, LDDQU; vector arithmetic † | any x87 or vector load | yes | `repeatedLoads`, `floatOperandReloaded` |
| 6 | A store is performed twice | fast strings; VPCOMPRESSB † | x87 and vector stores, unclear; strings † | yes | `repeatedStores`, `wideStoresRepeat` (A), `maskedStoreRestarts` (A) |
| 7 | An overwritten store is dropped | not visibly | yes, scope unclear | yes | assumed invisible |
| | **B. One instruction, several accesses** | | | | |
| 8 | Accesses of one instruction reorder | yes | gather and scatter; else not stated † | yes | `accessesReorder`, `loadsReorder`, `storesReorder`, `laterFaultFirst` |
| 9 | The lower of two overlapping scatter lanes wins | only for physical aliases | order unspecified | yes | `scatterOverlapReorders` (A); for aliases, `storesReorder` |
| 10 | String stores reorder | yes | no † | yes | `stringStoresReorder` |
| 11 | String loads reorder | unclear † | yes | yes | `stringLoadsReorder`; for the two operands of a repeated CMPSB, `accessesReorder` |
| 12 | An unneeded access is made or skipped | some instructions; string targets † | also CMOV and masked lanes | yes | `bitTestByteAccess`, `shiftByZeroSkipsStore`, `unselectedLaneTranslated`, `maskedLaneFault` (A), `cmovSkipsLoad` (A), `repProbesTarget` (I) |
| 13 | Stores survive a fault of their instruction | wide stores; more † | no † (ENTER does) | yes | `partialStoreOnFault`, `tornMoveTranslatesLate`, `tornLoadTranslatesLate`, `laterFaultFirst` |
| | **C. Weakly ordered instructions** | | | | |
| 14 | Non-temporal stores reorder with other stores | yes | yes | yes | `nonTemporalStoresReorder` |
| 15 | A non-temporal store tears | beyond an aligned 8 B | beyond an aligned 8 B, perhaps within | yes | `Atomicity.nonTemporal` |
| 16 | A non-temporal store lands inside a locked instruction | warned against | no | yes | assumed atomic |
| 17 | A non-temporal load passes older loads | no | yes | yes | `nonTemporalLoadsReorder` (A), any value |
| 18 | Direct stores reorder, but are atomic up to 64 B if aligned | yes | yes | yes | `Atomicity.direct` |
| 19 | CLFLUSH does not order stores | no | yes | yes | `clflushOrdersNothing` (A) |
| 20 | One-vendor weak instructions exist | ENQCMD, remote atomics | CLZERO, MCOMMIT | yes | CLZERO as 14; remote atomics are stuck; ENQCMD to RAM is refused; MCOMMIT stays off |
| | **D. What empties the store buffer** | | | | |
| 21 | A load passes SFENCE and LFENCE | yes | yes | yes | `BufferedFence.sfence`, `Fence.lfence` |
| 22 | Fetch, RDTSC or an APIC write passes MFENCE | yes | no | yes | `mfenceOrdersDataOnly` (I) |
| 23 | A control-register write does not drain | MOV CR8; the loads of MOV CR3 † | LMSW; MOV CR8 † | no | `cr8WriteKeepsBuffer`, `lmswKeepsBuffer` (A), `pdptesPassStores` (I) |
| 24 | WRPKRU does not drain | yes | no † (Zen 3 to 5 do not fence) | yes | `wrpkruKeepsBuffer` |
| 25 | Entering the kernel does not drain or refetch | INT n, SYSCALL; faults and interrupts † | SYSCALL; INT n, faults and interrupts † | yes | `deliveryKeepsBuffer`, `pageFaultKeepsBuffer`, `interruptKeepsPrefetch` (I) |
| 26 | An MSR write does not drain | x2APIC, TSC deadline, others | x2APIC, FS and GS base, others | yes, via SENDUIPI | `apicWriteKeepsBuffer`, `segmentBaseWriteKeepsBuffer` (A), `startupUnordered`, `startupLost` |
| 27 | OUT precedes older stores | unclear | no | if the kernel grants ports | assumed not to |
| 28 | RDTSC is sampled out of order | yes | yes | yes | one free clock per processor |
| 29 | A misaligned lock tears | no; may fault | no; may trap | yes | one `rmw` step; `checkSplitLock` |
| 30 | Transactions commit atomically | yes | absent | yes | stuck |
| 31 | A store waits forever | non-temporal; else not stated | not stated | yes | `Fair` |
| | **E. Accesses the program did not write** | | | | |
| 32 | An old translation is used | yes; per line † | yes; per line † | observable | `Tlb.Fill`, `rmwTranslatesTwice`, `linesTranslatedApart` |
| 33 | A fault follows widened rights | once; entries outlive it † | no; entries outlive it † | observable | `spuriousPageFault` (I), `Tlb.noteFault`, `Tlb.afterFault` |
| 34 | A page walk misses older stores | yes, but only a fetch faults, even after a drain | yes | observable | `walkSkipsBuffer`, `faultSkipsBuffer` (A), `earlyWalkFault` (I), `loadPassesWalk` (A) |
| 35 | Page flags are set early, without a drain | yes; dirty apart from the write, or on a read-only entry | yes; dirty early by PREFETCHW, for masked-out lanes, and apart from the write † | observable | `markKeepsBuffer`, `markPassesStore`, `dirtyMarkedApart`, `refusingEntryMarked` (I), `pagesTranslatedTwice` |
| 36 | An invalidation leaves entries behind | after CR4.PSE, CR4.PKE or MTRR writes; after setting CR4.SMEP † | upper levels, if so configured; after setting CR4.SMEP; Intel's cases † | no | `Walk.droppedBy`, `Step.shootdown`, `controlsKeepTlb`, `keysKeepTlb`, `invlpgbPassesIssuer` (A), `invlpgbSplits` (A), `invlpgbPassesTarget` (A), `invlpgbKeepsCode` (A), `invlpgbSkipsBystander` (A), `invlpgbSkipsOtherAsid` (A), `invlpgbSeesHighBits` (A) |
| 37 | Old code runs after an own store | until a jump or serializing † | no † | yes | stuck: `staleOwnCode` (I), `streamedCodeMissed`; a running REP: `repOutlivesCode` |
| 38 | Old code runs after another's store | until serializing | until serializing; 8 B patches defined | yes | `staleCode`; stuck: `patchUndefined` (I) |
| 39 | System tables are updated without a drain | unclear † | yes | observable | `markKeepsBuffer`, `postingKeepsBuffer` |
| | **F. Seen on hardware only** | | | | |
| 40 | A block copy that overwrites its source through another mapping stores wrong values | not stated † | no † | via mappings | `aliasedCopyUndefined` |
| 41 | An instruction is seen done in parts | no | no † | yes | `upperHalfApart` (A), `wideStoreHalvesApart` (A), `vmovddupReadsLess` (A), `vdppsHalvesApart` (A) |
| 42 | A store to a monitored line does not end MWAIT | from a device, in deep states | from a device or itself; before a load of the line † | yes (MWAITX) | `MonitorTriggered` |
| | **G. Memory types** | see section G | see section G | via mappings | stuck |

The model has these behaviours, which chips show and their vendor's manual does not admit:

- Intel: a reloaded operand of vector arithmetic (5), a repeated VPCOMPRESSB store (6), extra checks of a string target (12), early loads by MOV CR3 (23) and a fault at the second cache line of a store (32).
- AMD: a torn aligned 16-byte load on Zen 1 (1), a repeated string store on Zen 3 (6), no drain at MOV CR8 (23) and no fence at WRPKRU on Zen 3 to 5 (24).
- AMD, outside plain memory order: a REP that outlives its own code (37), instructions seen done in parts (41), a missed wake-up (42), and `suspendKeepsRf` (`Config/Choice`).
- Both: pushes left by a faulting ENTER (13), stores left buffered by a fault (25), translations left by a page fault (33) and wrong aliased copies (40).

## A. One access may not be one event

### 1. Atomic accesses
- **TSO:** every access is one indivisible event.
- **Intel:** bytes; aligned 2, 4 and 8 bytes; unaligned 2, 4 and 8 bytes inside one line; and, with AVX, 16 bytes through MOVAPS, MOVAPD, MOVDQA and their unmasked 128-bit VEX and EVEX forms (3A §11.1.1). Section 11.2.3.1 repeats only the aligned cases. Nothing wider is promised (1 §14.9, §15.7).
- **AMD:** any access inside an aligned 8 bytes; with AVX, any aligned 16-byte load or store (2 §7.3.2, 1 §3.9.1.3).
- **Union:** inside an aligned 8 bytes, plus Intel's 16-byte list when AVX is enumerated.
- **Example:** `store all-ones ‖ load`, same address and size, returning a mix of old and new bytes. At 8 bytes and offset 4, Intel forbids it and AMD allows it. With an aligned MOVUPS the manuals say the reverse.
- **Hardware:** Zen 1 tears the aligned 16-byte operand of a 256-bit VCVTPS2PD, so the AMD profile also keeps to Intel's list.

### 2. Torn pieces
- **TSO:** not covered.
- **Intel:** no order among the pieces, and a load need not use the order of the store (3A §11.2.3.1). Piece size is not given. The ordering rules apply to each piece against other instructions.
- **AMD:** other processors may interleave with a misaligned access (2 §7.3.2). Section 7.2 states its rules for aligned accesses only, while Table 7-4 has no alignment condition.
- **Union:** single bytes in any order, each ordered as usual against other instructions.
- **Example:** `line-crossing store ‖ load high byte; load low byte` seeing new then old, and the mirror image.
- **Machine:** without `tearInsideLine` an access is cut only at the end of a line, and a store under `storeTearsMidLine` also in its middle. Without `loadsReorder` or `storesReorder` the pieces go in rising order. The byte-wise accesses of entry 3 keep every cut and order.

### 3. Elements and lanes
- **TSO:** not covered.
- **Intel:** a string element is atomic if it lies in one line (3A §11.2.4). Nothing is said of vector lanes or of gather, scatter and masked elements.
- **AMD:** 2 §7.3.2 speaks of single loads and stores; 1 §3.9.1.3 covers only instructions that do nothing but one load or store. Lanes are not mentioned.
- **Union:** read literally, only bytes inside any multi-access instruction. We assume, relying on 2 §7.3.2, that each push and simple operand is its own access under entry 1. A lane of a wide access may tear, and so may an element of a repeated string instruction, gather or scatter, and a compressing store without a mask.
- **Example:** `32-byte aligned store ‖ aligned 4-byte load` returning a mixed value.
- **Machine:** without `tearInsideWord` and `tearIntoBytes`, an access is cut only at addresses that are multiples of 8, between masked lanes, and in the middle of an unmasked operand, as Zen 4 does at 64 bytes. Far pointers and 80-bit numbers that are stored in two, save areas, command blocks and unmasked compressing stores still tear into bytes.

### 4. Partial forwarding
- **TSO:** not covered, as sizes are uniform.
- **Intel:** only whole forwarding is shown (3A §11.2.3.5).
- **AMD:** a load may merge buffered bytes with memory bytes, or wait (2 §7.1.2, §7.2).
- **Union:** bytewise merge.
- **Example:** SB with byte stores, where `F` is a 2-byte load of the byte just stored and its neighbour. The outcome shows that `F` merged a buffered byte with a memory byte; a part that waits for the drain forbids it.
- **Machine:** `Profile.strict` waits for the drain, so it is tighter than a bytewise TSO.
- **Literature:** Alglave et al. (TOPLAS 2021, §5.4.3) give mixed-size axioms.

### 5. Repeated loads
- **TSO:** one read per operand.
- **Intel:** an AVX-512 operand that copies one memory element to all lanes may load it several times, visibly (1 §15.6.3). The AVX2 gathers and the unaligned load LDDQU may reload or load more (their pages).
- **AMD:** x87, MMX and vector instructions may read a location several times (2 §7.4.3); gathers too (4 §1.3.3).
- **Union:** each use of a broadcast element is a separate load. Vector arithmetic may load twice, as below. Other cases add nothing to entry 2.
- **Example:** `x = 1 ‖ add with a broadcast operand`, lanes disagreeing.
- **Hardware:** around denormals, Intel parts load the operand of vector arithmetic again. The first value decides the invalid, denormal and zero-divide exceptions, and may set its overflow, underflow and inexact flags without a fault. Its flags can stay if the second load faults. The second value decides the rest, so a NaN can appear with no trap. Comparisons to flags or masks, horizontal sums and conversions to or from general registers load once.

### 6. Repeated stores
- **TSO:** one write per store.
- **Intel:** a fast-string store may be repeated (3A §11.2.4.1, 1 §7.3.9.3), but before any store of a later instruction. Otherwise repeats are invisible (3A §11.2.3).
- **AMD:** x87 and vector instructions may write several times (2 §7.4.3). The text warns about uncached memory and does not say whether this shows on ordinary memory.
- **Union:** an element may be stored again until a later instruction's ordinary store reaches memory or the buffer drains, and a copy may load its source again first. An interrupt may find elements stored beyond the registers. A 512-bit VPCOMPRESSB may store its first bytes twice. On AMD a wide store made in pieces may be made twice, and so may the first lane of a masked store; we assume the rest of AMD's case is invisible on ordinary memory.
- **Example:** `rep stosb of 1 over x ‖ wait for x = 1; x = 2`, ending with `x = 1`.
- **Hardware:** recent Intel parts repeat stores of long copies and fills, and copies reload the source; Ice Lake repeats those of short copies too. Skylake repeats some after an interrupt or fault, Cascade Lake after a fault, and Zen 3 one byte after a fault. Intel parts from Ice Lake on repeat up to the first half of a 512-bit VPCOMPRESSB, or fault after it. Just after the thread has slept, Zen 4 stores the first lane of a 128-bit VEX masked store and then fetches the instruction again.

### 7. Store coalescing
- **TSO:** every store reaches memory.
- **Intel:** write-back stores may be combined (3A §11.2.5, §14.3) but always appear in program order (§14.10).
- **AMD:** a store that is later overwritten may never be performed (2 §7.2). The example leaves the instructions in between open. This conflicts with the store-order rule of the same section, which ranks lower in its priority list.
- **Union:** unresolved. Merging adjacent stores is invisible and needs no rule. Dropping a store across another store would break sequence locks, so we assume adjacent only.
- **Example:** `x = 1; y = 1; x = 2 ‖ MP`. TSO forbids the outcome; the loose reading allows it.

## B. One instruction, several accesses

### 8. Order inside an instruction
- **TSO:** the events of one instruction are separate and only partly ordered (Owens et al., TPHOLs 2009, §3.2).
- **Intel:** no order among the accesses of an unlocked instruction (3A §11.2.3.1). Gather, scatter and VMASKMOV pages say so again.
- **AMD:** no order for gather and scatter (4 §1.3.3); far-pointer loads are not atomic (1 §3.3.4); otherwise silent.
- **Union:** a store follows the loads that feed it, overlapping accesses keep their order, and the rest is free. Read literally, a store may even precede an unrelated load of its own instruction. This covers CMPS, ENTER, far transfers, PUSHA, register-state saves (FSAVE, XSAVE), matrix-tile and per-lane masked moves, and shadow-stack pushes.
- **Example:** `x = 1; y = 1 ‖ cmpsq` on `x` and `y`, with flags showing `x = 0, y = 1`. One operand assignment needs only separate events; seeing it under both needs reordering, as does MP on the two pushes of `enter 0,1`.
- **Machine:** without `laterFaultFirst` the accesses of common user instructions may still reorder, but a fault waits for the accesses before it. Some orders are fixed (A3, N41).
- **Hardware:** which data access faults first was fixed on each chip tested, while no mapping changed.

### 9. Overlapping scatter lanes
- **TSO:** not covered.
- **Intel:** elements that overlap, even partly, are written from low lane to high, and a fully overwritten one may be skipped. Lanes whose different addresses map to one physical location are not ordered (VPSCATTERDD).
- **AMD:** order unspecified but repeatable on a part, with no exception for overlap (4 §1.3.3).
- **Union:** any lane may win. This is visible to a single thread.
- **Example:** scatter two lanes to one address and read it back.

### 10. String stores
- **TSO:** in order.
- **Intel:** stores of one REP MOVS or REP STOS are unordered when fast strings are enabled, and ordered against all other stores. An interrupt splits the operation at an element boundary (3A §11.2.4.1).
- **AMD:** no exception for string stores (2 §7.2).
- **Union:** unordered.
- **Example:** `rep stos over x then y ‖ MP`.

### 11. String loads
- **TSO:** in order.
- **Intel:** no exception in 3A §11.2.2, but §11.2.3.1 promises no order inside one instruction.
- **AMD:** loads of different iterations may be reordered (2 §7.2).
- **Union:** unordered within one execution. A comparison may load past the element that ends it, up to its count and also beyond an unmapped page; these loads can race. A copy may load before its target is translated, also in ENTER and call gates. A copy or fill may stop up to a line before an element that fails, with later targets dirty.
- **Example:** `x = 1; y = 1 ‖ rep movs reading y then x`, copying `y = 1, x = 0`.
- **Hardware:** seen on every Zen part, and from Sapphire Rapids on for CMPSB, which loads up to a line of its source first.

### 12. Optional accesses
- **TSO:** takes the list of accesses as given.
- **Intel:** CMPXCHG writes back on failure. CMOV always loads. Bit tests may access the operand-sized word holding the bit. XSAVE may access components it does not save (1 §13.13). VMASKMOV never faults on unselected lanes but may set their page flags (entry 35); MASKMOVDQU may fault.
- **AMD:** CMPXCHG always writes. CMOV may fault when false. VMASKMOV may fault on unselected lanes but does not write them.
- **Union:** an optional access may be made or skipped. Neither manual says whether a memory shift by zero writes back, so both are allowed.
- **Example:** `unlocked failing cmpxchg on x ‖ x = 1` ending with `x = 0`. Likewise unlocked BTS against a store to the next byte.
- **Hardware:** unselected lanes of EVEX operands mark pages dirty and match data breakpoints on Zen 5, so both ends of any masked operand may be translated. On Ice Lake REP MOVS and STOS may fault as for a load at the next target (rarely on Skylake and Cascade Lake), and REP MOVS at the element just counted (`repProbesTarget`).

### 13. Stores before a fault
- **TSO:** no faults.
- **Intel:** an x87 or vector store wider than 8 bytes may complete some pieces and then fault (3A §11.1.1, §5.10.4.4). This can happen inside one page, so pieces are translated separately and may use different cached entries. Strings and scatters keep their progress. Otherwise a fault restores the state, except for POPAD's registers (§7.5).
- **AMD:** an interrupted instruction updates no state (2 §8.1.2), apart from strings, gathers and scatters.
- **Union:** by the manuals, only the cases above; gather and scatter may also have done lanes above the faulting one. Silicon goes further, so we let any store issued by a multi-access instruction stay. Pieces of a wide load, lanes of a masked load and the two parts of a saved register may likewise use different translations. No source shows a partial integer store of up to 8 bytes.
- **Example:** a 16-byte store across a mapped and an unmapped page; the handler reads the mapped half.
- **Machine:** under every profile a task switch, or a transfer that also writes the shadow stack, may fault after some of its stores.
- **Hardware:**
  - A faulting ENTER or PUSHA leaves its pushes on both vendors.
  - A masked load read its low lanes before its second page was mapped.

## C. Weakly ordered instructions

### 14. Non-temporal store order
- **TSO:** stores are in order.
- **Intel:** MOVNT* and MASKMOV stores are exempt from store order, with no direction given (3A §11.2.2; MASKMOV pages). SFENCE, MFENCE, locked and serializing instructions, interrupts, uncached accesses and XEND flush them (3A §14.3).
- **AMD:** both directions are explicit (2 Table 7-4, notes h and j); similar flush events, and same-address order is kept (§7.1.2, §7.5.2). The instruction pages say weakly ordered against everything; note c forbids passing older loads, and we follow the table. Adds MOVNTSS and MOVNTSD.
- **Union:** may pass, or be passed by, any non-overlapping store; never passes an older load. This is Ex86's order on write-back memory.
- **Example:** `movnti x; y = 1 ‖ MP` and `x = 1; movnti y ‖ MP`.

### 15. Non-temporal store atomicity
- **TSO:** atomic.
- **Intel:** a partly filled buffer leaves in aligned 8-byte chunks in any order (3A §14.3.1). The unaligned and 16-byte promises do not apply.
- **AMD:** the 8-byte rule is unconditional in 1 §3.9.1.3 but limited to cacheable accesses in 2 §7.3.2, and non-temporal stores are not cacheable (§7.5.2).
- **Union:** bytes on the weakest reading. We assume that a store inside an aligned 8 bytes is atomic, relying on Volume 1.
- **Example:** `movntdq ‖ movdqa` returning one new half.

### 16. Non-temporal store against a lock
- **TSO:** no store lands inside a locked instruction.
- **Intel:** locked instructions are atomic against everything, yet software is told not to stream into a line that holds a semaphore, and to use one size per semaphore (3A §11.1.2.2).
- **AMD:** atomic, no such warning (2 §7.3.3).
- **Union:** unknown. We assume atomic, as Ex86 has it.
- **Example:** `movnti x, 10; sfence ‖ lock inc x` ending with `x = 1`.

### 17. Non-temporal loads
- **TSO:** loads are in order.
- **Intel:** the hint of MOVNTDQA does not change the memory type, though it may act on write-back memory (its page; 4 MSR 540H); 1 §12.10.3 calls non-temporal loads weakly ordered on write-combining memory.
- **AMD:** the load is treated as write-combining and weakly ordered, with no condition on memory type (its page). Such a load may pass older loads; the page asks for MFENCE and 2 Table 7-4 note b for LFENCE. Note c keeps later stores behind it, and we follow the table.
- **Union:** may return a value older than an earlier load allows. It is the only data load that can pass a load of another instruction, so a store-buffer machine cannot express it without extra state.
- **Example:** `x = 1; y = 1 ‖ MP` with MOVNTDQA as the second load.
- **Machine:** the load is checked and made as usual, and may then return any value, even one that the processor's own older store rules out.
- **Literature:** Ex86 leaves it out as ambiguous.

### 18. Direct stores
- **TSO:** ordinary stores.
- **Intel:** MOVDIRI and MOVDIR64B order like non-temporal stores. The aligned store is one write, even at 64 bytes. A misaligned MOVDIRI is two writes in either order, and the 64-byte source load may tear (their pages).
- **AMD:** the same (their pages).
- **Union:** the same.
- **Example:** entry 14's examples; and `movdir64b ‖ load last byte; load first byte` never seeing new then old, nor the mirror image.

### 19. Cache flushes
- **TSO:** no such instruction. Without persistence a flush is visible only as a barrier for non-temporal stores.
- **Intel:** CLFLUSH is ordered with all stores. CLFLUSHOPT and CLWB follow only older stores to the line, fences and locked instructions (3A §11.2.2, their pages).
- **AMD:** CLFLUSH and CLFLUSHOPT are ordered with same-line stores, fences and locks; on parts without CLFLUSHOPT, CLFLUSH is ordered only by MFENCE. CLWB follows older stores to its address (their pages).
- **Union:** a permission check and no ordering.
- **Example:** `movnti x; clflush z; y = 1 ‖ MP`. Intel forbids, AMD allows.

### 20. One-vendor instructions
- **Intel:** ENQCMD's 64-byte device write may pass older stores (its page). AADD, AAND, AOR and AXOR are atomic updates ordered like non-temporal stores, on write-back memory only (ISE §5.4, §5.5; not yet in the SDM).
- **AMD:** CLZERO zeroes a line with no atomicity promise; we read it as a non-temporal store under entry 14. MCOMMIT waits for older stores to certain memory and orders as SFENCE (their pages).
- **Union:** each exists only where its feature is enumerated, with that vendor's rule.
- **Example:** `clzero x; y = 1 ‖ MP` with `x` starting non-zero.
- **Machine:** AADD, AAND, AOR and AXOR are stuck once their address passes its checks.

## D. What empties the store buffer

### 21. SFENCE and LFENCE
- **TSO:** both do nothing.
- **Intel:** SFENCE orders stores only. LFENCE waits for older instructions to finish locally, not for their stores. The two together are not MFENCE (their pages, 1 §11.4.4.3).
- **AMD:** the same for memory. LFENCE holds back execution only where configured or enumerated, and that is retirement order, not a drain (2 §7.6.4).
- **Union:** SFENCE is a marker in the buffer. LFENCE matters only for entries 17, 26, 28 and 34. Both manuals list SFENCE among draining events (SDM 3A §14.10, APM 2 §7.5.1), but neither makes later loads wait.
- **Example:** SB with SFENCE, LFENCE or both: allowed.

### 22. MFENCE
- **TSO:** the thread stops until its buffer is empty.
- **Intel:** MFENCE orders loads and stores only. Instruction fetch, RDTSC and non-serializing MSR writes may pass it (MFENCE and RDTSC pages, 3A §13.12.3, though §13.5.4.1 uses MFENCE alone). Locked instructions likewise do not wait for execution (§11.2.5).
- **AMD:** fully serializing (2 §7.6.4).
- **Union:** later loads and stores wait for the drain; fetch, RDTSC and non-serializing MSR writes may run before it. A machine that stops the thread at MFENCE is too strong for those three. The walk of a later access may also set its flags first; neither manual rules that out for Intel, and it is untested.
- **Example:** entries 26, 28 and 38 with MFENCE alone.

### 23. Serializing instructions
- **TSO:** not covered. These drain the buffer and refetch.
- **Both:** CPUID, IRET, RSM, LGDT, LIDT, LLDT, LTR, INVD, WBINVD, WBNOINVD, INVLPG, INVPCID, moves to debug registers and to control registers other than CR8, and most WRMSR (SDM 3A §11.3; APM 2 §7.6.4; instruction pages). Intel covers INVPCID only indirectly, in §5.10.4.3. INVD also discards modified cache lines, so memory may revert; it is not modelled.
- **Intel only:** SERIALIZE, LMSW, INVEPT, INVVPID.
- **AMD only:** MFENCE, MOV CR8, INVLPGA, TLBSYNC. Reads of control registers are unclear in both.
- **Union:** the common list, plus instructions that exist on one vendor only. MOV CR3 may load the top entries of PAE paging before it drains. HLT, MWAIT, PAUSE and SWAPGS are in neither list.
- **Example:** SB with each instruction.

### 24. WRPKRU
- **Intel:** later accesses wait for the new rights; nothing about older stores (its page).
- **AMD:** orders loads and stores on both sides (its page).
- **Union:** no fence.
- **Example:** SB with WRPKRU. AMD's manual forbids it, Intel's allows it.

### 25. Control transfers that drain
- **TSO:** not covered.
- **Intel:** exceptions and interrupts drain (3A §14.10); refetch is not promised. After INT n, SYSCALL, SYSRET, SYSENTER, SYSEXIT, ERETS, ERETU and far transfers, later instructions may run before older stores are visible (their pages). For INT n the two statements conflict.
- **AMD:** interrupts and exceptions are serializing (2 §7.5.1). System-call instructions are in no list.
- **Union:** no way into the kernel drains. IRET does (23); ERETS and ERETU do not. User interrupts and UIRET neither drain nor refetch (3A ch. 9 is silent).
- **Example:** SB with `F` entering a handler that does the load.
- **Hardware:** after a fault the handler's load passes some older stores on parts of both vendors, against both texts. On AMD external interrupts and ordinary stores are treated the same way with little direct evidence.

### 26. MSR writes that do not serialize
- **Intel:** x2APIC registers, TSC deadline, speculation controls, PKRS and others, in an open-ended list (3A §11.3); also WRMSRNS, WRMSRLIST and UWRMSR. An interrupt sent this way may arrive before older stores unless MFENCE then LFENCE precede it (§13.12.3). The user-mode SENDUIPI updates its descriptor under a lock, and its page states no order against older stores.
- **AMD:** x2APIC, SPEC_CTRL, PRED_CMD (2 §7.6.4), FLUSH_CMD (ch. 6), and the FS and GS base registers when enumerated (3 App. E). MFENCE suffices (2 §16.11.2).
- **Union:** no drain for any of them, nor for the update by SENDUIPI (39). APIC accesses stay in order among themselves. Messages arrive in any order (SDM 3A §13.7) and after any delay, and a startup signal may be lost, since it is not retried (§13.6.1).
- **Example:** `x = 1; send interrupt ‖ handler reads x = 0`.
- **Machine:**
  - Nothing bounds the delay, so the usual INIT, startup, startup may never start a processor, or the INIT may reset it after it has started; neither waiting nor resending prevents that.
  - `withOrderedStartup` delivers these signals after all older ones to the same processor, but INIT may pass a startup signal. A startup signal is then lost only if it arrives before the INIT is taken (`startupLost`) or a later one replaces it, so resending until the processor answers works.
  - One timer interrupt at a time may be on its way, also after the timer was stopped, and may take a newer vector. Bit 12 of its entry shows it, disabling the APIC completes it (or on AMD may drop it), and INIT drops it.
- **Hardware:** on Zen 4 and 5 a load may pass a write to the APIC (A22).

### 27. Port input and output
- **Intel:** 3A §11.2.5 drains before any port access. Volume 1 Table 20-1 makes IN wait, but for OUT delays only the next instruction.
- **AMD:** port accesses are strongly ordered with memory accesses (2 Table 7-4 note d; 1 §3.8.2).
- **Union:** a device sees an OUT after older stores (A8). A repeated INS or OUTS is checked and drained once per run of elements, which are transferred in order; a zero count is at most checked. A misaligned access is one event, or its aligned parts or bytes in any order.
- **Example:** `x = 1; out` with a device that then reads `x = 0` is forbidden.

### 28. Timestamps
- **TSO:** no clock.
- **Intel:** RDTSC is unordered with other instructions but increases on each processor (3B §20.17). RDTSCP waits for older loads, not stores; later instructions may start first.
- **AMD:** RDTSC is unordered; RDTSCP waits for older instructions to retire (their pages).
- **Union:** the value may be sampled before older instructions or after younger ones. This shows only when clocks are compared across processors or with a timer.
- **Example:** `t0 = rdtsc; y = 1 ‖ r = y; t1 = rdtsc` with `r = 1, t1 < t0` on synchronized clocks.
- **Machine:** clocks that advance independently, and a timer interrupt that may arrive late, cover these outcomes. The counter is the clock plus `tscAdjust`; writes change only the latter, so the clock never goes back.

### 29. Split locks
- **TSO:** aligned only.
- **Intel:** atomic at any alignment (3A §11.1.2.2, §11.2.3.1); may be configured to fault (§11.1.2.3) or trap (3B §20.3.1.6).
- **AMD:** atomic (2 §7.3.3), though 1 §3.9.1.3 asks that all accesses use the same technique; may trap.
- **Union:** one event. An unlocked misaligned reader can still tear on its own side.
- **Example:** `xchg across a line ‖ load high byte; load low byte` never seeing new then old, nor the mirror image.
- **Machine:** on Intel, bit 29 of MSR 33H turns a lock that crosses a line into an alignment fault. Bit 2 of DEBUGCTL makes such a lock raise a debug trap outside the kernel.

### 30. Transactions
- **Intel:** a committed RTM region is atomic and orders like a locked instruction; XBEGIN alone is no fence; an abort discards stores (1 §17.3.6). Commit is never promised. Suspended load tracking drops read atomicity.
- **AMD:** absent.
- **Union:** a feature, which a part has if the opcodes decode, listed or not. Always aborting describes only parts with RTM disabled, so it is not a safe default.
- **Example:** SB with an aborted region: not forbidden by the text. With an empty committed region: forbidden.

### 31. Progress
- **TSO:** assumes each store eventually leaves the buffer.
- **Intel:** not stated. An unfenced non-temporal store may stay invisible (1 §10.4.6.2). Locks are not fair (3A §11.1).
- **AMD:** stores may be delayed arbitrarily (2 §7.2).
- **Union:** a premise on runs, which excludes unfenced non-temporal stores.
- **Example:** `x = 1; spin ‖ wait for x` terminating.

## E. Accesses the program did not write

Addresses are translated by walking a tree of page tables in memory. A processor caches finished translations (the TLB) and upper-level entries of the tree, and instructions such as INVLPG discard them. Each entry has a present bit, rights, and accessed and dirty flags that the processor sets.

### 32. Stale translations
- **TSO:** fixed addresses.
- **Both:** a valid translation, or an upper-level entry, may be cached at any time without an access, kept after the table changes, and dropped at any time. Not-present entries are never cached (SDM 3A §5.10.2.3, §5.10.3.1; APM 2 §5.5.3, §7.3.1).
- **Intel:** also admits several entries for one address, with either used (3A §5.10.2.3), and several TLBs (§5.10.2.2).
- **Union:** the cache is a set. Eviction is a free step, and so is a fill. A cached translation grants an access only if its accessed flags were set (entry 35). After EFER.NXE or the PAT register changes, an entry may follow the old or the new value. The load and the store of an unlocked read-modify-write may be translated apart, and so may the two cache lines of one access.
- **Example:** `invlpg a; remap a; mfence; load a` reading the old frame (after APM 2 §7.3.1, SDM 3A §14.7).
- **Hardware:** on Intel parts, `remap a; add [a], 1` loads from one frame and stores to the other. On Skylake, Sapphire and Emerald Rapids a store whose page was taken away faulted at the start of its second line.

### 33. Spurious page faults
- **Intel:** after a page is made writable, executable or (without SMEP) user-accessible with no invalidation, one stale fault may occur, and it removes the entry (3A §5.10.4.1, §5.10.4.3).
- **AMD:** removing a restriction needs no invalidation; current parts walk again from memory before reporting a fault (2 §5.5.3).
- **Union:** once the change has reached memory, may fault once per processor, context, 4 KiB of addresses and kind of access (fetch or data). A fault that is raised removes the upper-level entries for its address, and the translation only for that part and kind. What was cached afresh after the failed lookup may stay, and so may a global page from another context that allows the access. A fault that is suppressed, put off or replaced by another before it is raised need not remove anything.
- **Example:** `read a; make a writable; write a` faulting.
- **Hardware:** after a data fault old code still runs at the address on both vendors, and after a fetch fault Zen parts still read the old frame. In a guest on Ice Lake the rest of a large page keeps its old frame. On six Intel parts, Zen 4 and Zen 5 a guest's fault removes the entry also if it exits. On Intel it does if it ends in a double fault or a shutdown, and so does a gather's fault that is put off.

### 34. Page walk order
- **Intel:** walk reads are outside the ordering examples (3A §11.2.3.1) and may pass locked and I/O instructions (§11.1.2.2, §11.2.5). A walk for a fetch may miss an older store unless serialized (§5.10.4.3). Making an entry present needs no invalidation, provided its last removal was invalidated.
- **AMD:** an invalidation must follow the table update (2 §7.3.1); upgrades are found without one (§5.5.3).
- **Union:** one read per level, at any time since the last invalidation, with or without own buffered stores. A walk through an entry not yet marked accessed ends at a serializing instruction. An access may fault after its own buffered store made the page present: on Intel only a fetch, on AMD any access, since the repeat walk is defined on memory. With entry 25 this includes the walks made while entering a handler.
- **Example:** `mark present; load a` faulting.
- **Machine:** on AMD fetches and loads may run in order while an access waits for its walk, up to a lock, MFENCE, MONITOR, a serializing instruction, some APIC accesses (A15), or the start of a fault, an interrupt or a system call from user code (`Machine/ReadAhead`). They do not stop at LFENCE, though Zen 3 to 5 do.
  - A load may miss a flag that such a walk sets, also after a lock, a load, a software interrupt, a system call or a call gate, while the byte holds the value that the walk left. If a store has put that value there, the load may return an entry that nobody wrote and no chip has shown.
  - If two operands of one instruction, as of CMPS, reach one frame by different pages, one may get bytes read for the other.
  - Code read this way runs as it was read, under any of the narrowings in `CLAIM.md`.
- **Hardware:** `y = 1; map a ‖ store a; r = y` ends with no fault and `r = 0` on Zen 3 to 5, also with a cache flush or the stack check of ENTER for the store, and on Zen 4 the frame of a fault. A guest on Zen 4 shows it for entries of either table.

### 35. Accessed and dirty flags
- **Intel:** set by locked updates (3A §11.1.2.1) that are outside the ordering examples. Accessed may be set speculatively (§5.10.2.3). On processors without CET, dirty may be set in an entry just made read-only; with CET, never in a read-only entry, though the section also says that every write sets it (§5.8). Section 14.10 could be read as draining.
- **AMD:** atomic updates (2 Table 7-1), absent from the drain list (§7.5.1). Accessed may be speculative, dirty not, except by PREFETCHW (its page). Rarely dirty is set with no write, as for an empty mask (§5.4.2). A dirty update may walk through cached upper entries (§5.5.3).
- **Union:** an atomic update of the entry the walk reached, possibly through stale upper entries, with no drain. It may pass a buffered store to the same entry. A write that finds either flag clear may set dirty and then translate again, so it can fault or land in another page. A12 says when it may reach the old frame. On Intel with CET, a write may mark an entry that is itself read-only only while CR0.WP is clear.
- **Example:** SB with `F` a store to a page whose dirty flag is clear: allowed. (Accessed flags cannot tell, as they may be set early.)
- **Hardware:** On Intel a write across two pages may mark both and then fault on the first.

### 36. What invalidation clears
- **Intel:** INVLPG clears all upper-level entries of the current context, and setting CR4.SMEP also flushes (3A §5.10.4.1). The top entries of 32-bit PAE paging are loaded into registers (§5.4.1).
- **AMD:** INVLPG may clear only the path to the address when the kernel sets EFER.TCE. Current parts read PAE top entries on demand. Changing CR4.PSE, setting CR4.PKE or writing an MTRR also flushes (2 §5.5.3). The AMD-only INVLPGB invalidates on other processors and completes at TLBSYNC.
- **Union:** only what both clear is surely gone (`controlsKeepTlb`, `keysKeepTlb`). INIT need not clear anything: SDM 3A §12.1 and APM 2 §5.5.3 say it does, their Tables 12-1 and 14-1 that it does not. PAE top entries are loaded when CR3 or a paging control is written, or read again at any time.
- **Example:** change an upper entry, invalidate an unrelated address, and load through the old entry.
- **Machine:** each processor, the issuer included, drops the translations of an INVLPGB between two instructions, at any time before the issuer's TLBSYNC ends.
  - It need not wait for the stores that the issuer (`invlpgbPassesIssuer`) or it (`invlpgbPassesTarget`) has buffered, non-temporal stores through those translations included. Zen 3 to 5 pass the issuer's stores after INVLPGB, never older ones. Older stores of a target that is not skipped have landed when TLBSYNC ends.
  - Under `invlpgbSplits` this may take two steps, as on Zen 3 and 4, also under `withOrderedShootdowns`. The first waits only for the issuer, and any access may still use the dropped pages of linear addresses, as accesses under way do on these chips. The second waits as above, and drops those pages, but not what was walked in between.
  - It drops all the code it fetched early in the last step, or keeps it (`invlpgbKeepsCode`), since the manual names only translations.
  - A processor that runs in another context than the one named need only have evicted the translations: it may keep its buffered stores, code and early reads (`invlpgbSkipsBystander`, or `invlpgbSkipsOtherAsid` under another ASID or in a guest), also under `withOrderedShootdowns`.
  - If a context is named, global pages may stay (AMD erratum 1455). If an address is named, a 4 MiB page may stay, as on Zen 3 to 5, and with a 32-bit or 16-bit address everything may stay if any of bits 56 to 52 of RAX is set (`invlpgbSeesHighBits`). Both are against APM 3 INVLPGB. A 4 MiB page may also outlast INVVPID by address, as on Sapphire to Granite Rapids.

### 37. Self-modifying code
- **TSO:** code is fixed.
- **Intel:** model-specific unless a jump or a serializing instruction follows (3A §11.1.3). Through a different linear address, serializing is needed (§14.6, written for older parts). Page-flag updates may escape detection (§5.8).
- **AMD:** seen at once, by physical address (2 §7.6.1).
- **Union:** unspecified until serializing, or a jump with the same linear address.
- **Example:** store over the next instruction and fall into it.
- **Machine:** under `staleOwnCode`, running the changed bytes may be stuck until the processor serializes or jumps (A21). Non-temporal stores may wait in a buffer that a fetch need not empty (SDM 3A §14.3.1, APM 2 §7.5.2): under `streamedCodeMissed` the machine makes no claim until the processor serializes.
- **Hardware:** a repeated string instruction that is overwritten may go on.

### 38. Cross-modifying code
- **Intel:** the executing processor must see a flag and then serialize (3A §11.1.3).
- **AMD:** the same, where MFENCE counts and a lock does not. One store inside an aligned 8 bytes may also patch live code, with listed old-and-new mixes, and stores reach the fetcher in program order (2 §7.6.1). Fetch is unordered with loads (§7.1.1).
- **Union:** unspecified until serializing.
- **Example:** `write code; y = 1 ‖ wait for y; jump` running old bytes.
- **Machine:** the bytes of an instruction inside an aligned 8 are read at once. If they change during the fetch it starts again, so endless patching can starve it. Under `staleCode` old code may run, on AMD never after newer code. It may be stuck if a device, a table flag or an implicit update changed it. Under `patchUndefined` so may any byte that another changed since the processor last serialized.
- **Hardware:** old code ran after a lock on some processors. Six Intel ones fetched the two cache lines of one instruction in either order, which `withCurrentCode` forbids. Intel lists errata for this on other parts.

### 39. System tables
- **Both:** the processor reads tables that describe segments, tasks and interrupt entry points (gates). It atomically updates their accessed and busy bits, and the in-use marks on shadow stacks (SDM 3A §11.1.2.1, 1 ch. 18; APM 2 Table 7-1, §18.6). Intel adds user-interrupt descriptors (3A ch. 9). Whether these drain on Intel is as unclear as in entry 35.
- **Union:** those updates are atomic with no drain. We take the marks on shadow stacks, which both manuals call locked accesses, to drain. Descriptor, gate and task-segment reads and frame pushes are ordinary accesses under entries 1, 2 and 8.
- **Example:** rewrite a 16-byte gate while another processor takes that interrupt; and SB with `F` a segment load that sets the accessed bit.
- **Hardware:** Zen 3 to 5 may read a descriptor before the offset or stack pointer that goes with its selector, and the new stack pointer before a gate's second half, when these lie in two cache lines. They may read these early: the outer stack and the shadow frame of a far return, CS in an IRET, the second half of a descriptor for LAR and LSL, the vector of INT under VME and the padding of SAVEPREVSSP (`loadsReorder`). The machine may then read them also where they are not needed.

## F. Seen on hardware only

### 40. Aliased block copy
- **TSO:** a processor's loads see its own older stores.
- **Intel:** fast strings work on groups of elements, under conditions that depend on the two addresses (1 §7.3.9.3). Aliases are not mentioned.
- **AMD:** a processor sees its own accesses in program order (2 §7.2), with no exception.
- **Union:** when one frame is mapped twice and REP MOVS reads a byte that it also writes through the other address, within 64 bytes of the element's target, the element stored may be any value, unless it is copied onto itself. This is visible to a single thread.
- **Example:** `rep movsb` of two bytes from `x` to an alias of `x + 1`, where the second byte copied is the old value of `x + 1`.
- **Machine:** REP MOVS may mark a page dirty up to 64 bytes before it gets there, which is looser than APM 2 §5.4.2. Pointers with different tags count as two mappings (not seen on a chip).

### 41. Instructions done in parts
- **TSO:** not covered.
- **Intel:** none of these.
- **AMD:** not in the manual.
- **Union:** the upper half of a 256-bit or 512-bit operand is an access of its own, which wraps at the end of a 16-bit or 32-bit address range. A 256-bit VMOVDDUP skips the lanes it does not use. A 256-bit VDPPS adds up one half first, which changes the flags it faults with.
- **Example:** VMOVDDUP runs although the last 8 bytes of its operand are unmapped.

### 42. Waking from MWAIT
- **TSO:** not covered.
- **Intel:** a write-back store to the line ends the wait; above C1 a device's store may not (2 MWAIT, 3A §11.10.4).
- **AMD:** a store from another processor ends it (3 MWAIT).
- **Union:** a wait may end at any time. It must end once another processor's plain, string or locked write changes the line, if the waiter loaded from the line after MONITOR, as both manuals tell software to do. Only a plain load counts, and only if its own buffered store does not answer it: a waiter that cleared the flag with a plain store needs MFENCE before it reads the flag.
- **Example:** `monitor x; mwait ‖ x = 1` may wait forever; `monitor x; r = x; mwait ‖ x = 1` with `r = 0` may not.
- **Hardware:** Zen 2 to 5 miss the store when the line was never in the waiter's cache. Losing it from the cache ends the wait.

## G. Memory types (not modelled)

Sources: SDM 3A §14.3, APM 2 §7.4 and Table 7-4, Ex86 Figs. 2 and 6.

- **Uncached:** accesses wait for older ones, but a later cached load may pass an uncached store.
- **Write-combining:** stores order like non-temporal stores. AMD lets such loads pass older loads and stores; Ex86 never saw that on Intel. Intel's locks may not order them, though Ex86 has them ordered.
- **Write-through and write-protected:** ordered among themselves like write-back. AMD lets a write-through store pass a write-combining one; Ex86 forbids that on Intel, and omits write-protected.
- **AMD only:** cache-disable (CD) and coherent write-combining (WC+).
- A non-temporal hint is ignored on uncached memory (Intel); a direct store is not.
- Mapping one frame with two types, or differing types across processors, is unsupported.

## No difference in the manuals

- Sibling hardware threads follow the same rules (SDM 3A §11.7.9; the APM makes no exception).
- Independent stores are seen in one order by third parties, and causality holds (SDM 3A §11.2.2, APM 2 §7.2).
- PREFETCH, CLDEMOTE and PAUSE have no effect on data. A prefetch may cache a translation and set accessed flags (entries 32, 35).
- MOVRS and its vector and tile forms are ordinary loads (ISE ch. 6).
- MONITOR and UMONITOR order as loads (SDM pages; the APM is silent).
- An unlocked read-modify-write is a load and then a store, as in TSO, including the write-back of a failing CMPXCHG (entry 12).
- CMPXCHG16B with LOCK, and Intel's CMPccXADD, are ordinary locked instructions.
