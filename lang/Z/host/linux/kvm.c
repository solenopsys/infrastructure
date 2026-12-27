// Linux owns the VM. The guest sees only RAM and a System V function call.
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <linux/kvm.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

enum {
    MiB = 1 << 20, RAM = 32 * MiB, STOP = 0x4000, SOURCE = 0x5000,
    MAX_SOURCE = 4096, CODE = MiB, MAX_CODE = 64 * 1024,
    SCRATCH = 2 * MiB, ARENA = 6 * MiB, STACK_TOP = 16 * MiB,
};

static void fail(const char *message) {
    fprintf(stderr, "z vm: %s\n", message);
    exit(1);
}

static int checked(int rc, const char *name) {
    if (rc < 0) {
        perror(name);
        exit(1);
    }
    return rc;
}

#define KVM(fd, request, arg) checked(ioctl(fd, request, arg), #request)

static FILE *open_input(const char *path) {
    FILE *file = fopen(path, "rb");
    if (!file) { perror(path); exit(1); }
    return file;
}

static uint64_t load_guest(uint8_t *mem, const char *path) {
    FILE *file = open_input(path);
    Elf64_Ehdr hdr;
    if (fread(&hdr, sizeof hdr, 1, file) != 1 ||
        memcmp(hdr.e_ident, ELFMAG, SELFMAG) || hdr.e_ident[EI_CLASS] != ELFCLASS64 ||
        hdr.e_machine != EM_X86_64 || hdr.e_type != ET_EXEC ||
        hdr.e_phentsize != sizeof(Elf64_Phdr) || hdr.e_phnum > 64 ||
        hdr.e_phoff > RAM) fail("expected a static x86-64 guest ELF");
    int entry = 0;
    for (unsigned i = 0; i < hdr.e_phnum; i++) {
        Elf64_Phdr ph;
        if (fseek(file, hdr.e_phoff + i * sizeof ph, SEEK_SET) ||
            fread(&ph, sizeof ph, 1, file) != 1) fail("invalid ELF header");
        if (ph.p_type == PT_INTERP || ph.p_type == PT_DYNAMIC) fail("dynamic guest");
        if (ph.p_type != PT_LOAD) continue;
        if (ph.p_vaddr < STACK_TOP || ph.p_vaddr >= RAM ||
            ph.p_memsz > RAM - ph.p_vaddr || ph.p_filesz > ph.p_memsz ||
            ph.p_offset > RAM) fail("guest segment outside image region");
        if (fseek(file, ph.p_offset, SEEK_SET) ||
            fread(mem + ph.p_vaddr, 1, ph.p_filesz, file) != ph.p_filesz)
            fail("truncated guest segment");
        if ((ph.p_flags & PF_X) && hdr.e_entry >= ph.p_vaddr &&
            hdr.e_entry < ph.p_vaddr + ph.p_filesz) entry = 1;
    }
    fclose(file);
    if (!entry) fail("missing guest entry");
    return hdr.e_entry;
}

static void setup_cpu(int kvm, int cpu, uint8_t *mem) {
    struct kvm_cpuid2 *features = calloc(1, sizeof *features + 256 * sizeof(struct kvm_cpuid_entry2));
    if (!features) fail("cannot allocate CPU features");
    features->nent = 256;
    KVM(kvm, KVM_GET_SUPPORTED_CPUID, features);
    KVM(cpu, KVM_SET_CPUID2, features);
    free(features);
    // Identity map guest RAM with 2 MiB pages. No devices or guest kernel.
    uint64_t *tables = (uint64_t *)mem;
    tables[0x1000 / 8] = 0x2003;
    tables[0x2000 / 8] = 0x3003;
    for (int i = 0; i < RAM / (2 * MiB); i++)
        tables[0x3000 / 8 + i] = (uint64_t)i * 2 * MiB | 0x83;
    mem[STOP] = 0xf4; // HLT after the guest returns
    struct kvm_sregs s;
    KVM(cpu, KVM_GET_SREGS, &s);
    s.cr3 = 0x1000;
    s.cr4 = (1u << 5) | (1u << 9) | (1u << 10); // PAE, OSFXSR, OSXMMEXCPT
    s.cr0 = (1u << 31) | 0x33; // protected mode, paging, FPU
    s.efer = (1u << 8) | (1u << 10);
    s.cs = (struct kvm_segment){ .limit = UINT32_MAX, .selector = 8,
        .type = 11, .present = 1, .s = 1, .l = 1, .g = 1 };
    s.ds = s.es = s.ss = s.fs = s.gs = (struct kvm_segment){
        .limit = UINT32_MAX, .selector = 16, .type = 3, .present = 1,
        .s = 1, .db = 1, .g = 1 };
    KVM(cpu, KVM_SET_SREGS, &s);
}

static uint64_t invoke(int cpu, struct kvm_run *run, uint8_t *mem, struct kvm_regs regs) {
    regs.rflags = 2;
    regs.rsp = STACK_TOP - 24;
    *(uint64_t *)(mem + regs.rsp) = STOP;
    KVM(cpu, KVM_SET_REGS, &regs);
    KVM(cpu, KVM_RUN, 0);
    KVM(cpu, KVM_GET_REGS, &regs);
    if (run->exit_reason != KVM_EXIT_HLT || regs.rip != STOP + 1) {
        fprintf(stderr, "unexpected KVM exit %u at %#llx\n", run->exit_reason, regs.rip);
        exit(1);
    }
    return regs.rax;
}

static uint64_t number(const char *s) {
    char *end;
    errno = 0;
    uint64_t n = strtoull(s, &end, 0);
    if (errno || end == s || *end || *s == '-') fail("expected an unsigned integer");
    return n;
}

int main(int argc, char **argv) {
    if (argc != 5) fail("usage: z vm FILE.nz A B | z emit TARGET FILE.nz");
    const int emit = !strcmp(argv[2], "--emit");
    uint64_t target = 0;
    if (emit) {
        if (!strcmp(argv[3], "aarch64")) target = 1;
        else if (!strcmp(argv[3], "riscv64")) target = 2;
        else if (strcmp(argv[3], "x86_64")) fail("expected x86_64, aarch64 or riscv64");
    }
    const uint64_t a = emit ? 0 : number(argv[3]), b = emit ? 0 : number(argv[4]);
    uint8_t *mem = mmap(NULL, RAM, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (mem == MAP_FAILED) fail("cannot allocate guest RAM");
    uint64_t entry = load_guest(mem, argv[1]);
    FILE *source = open_input(argv[emit ? 4 : 2]);
    size_t len = fread(mem + SOURCE, 1, MAX_SOURCE + 1, source);
    if (ferror(source) || len > MAX_SOURCE) fail("invalid source or more than 4096 bytes");
    fclose(source);
    int kvm = checked(open("/dev/kvm", O_RDWR | O_CLOEXEC), "/dev/kvm");
    if (KVM(kvm, KVM_GET_API_VERSION, 0) != KVM_API_VERSION) fail("unsupported KVM API");
    int vm = KVM(kvm, KVM_CREATE_VM, 0);
    struct kvm_userspace_memory_region region = { .memory_size = RAM, .userspace_addr = (uintptr_t)mem };
    KVM(vm, KVM_SET_USER_MEMORY_REGION, &region);
    int cpu = KVM(vm, KVM_CREATE_VCPU, 0);
    int size = KVM(kvm, KVM_GET_VCPU_MMAP_SIZE, 0);
    struct kvm_run *run = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, cpu, 0);
    if (run == MAP_FAILED) fail("cannot map vCPU");
    setup_cpu(kvm, cpu, mem);
    // System V argument seven follows the guest return address.
    *(uint64_t *)(mem + STACK_TOP - 16) = target;
    alarm(5);
    int64_t bytes = (int64_t)invoke(cpu, run, mem, (struct kvm_regs){
        .rip = entry, .rdi = SOURCE, .rsi = len, .rdx = SCRATCH,
        .rcx = ARENA, .r8 = CODE, .r9 = MAX_CODE });
    if (bytes == -2) fail("compiler arena exhausted");
    if (bytes == -3) fail("output buffer exhausted");
    if (bytes <= 0 || bytes > MAX_CODE) fail("invalid or unsupported source");
    fprintf(stderr, "guest emitted %" PRId64 " bytes\n", bytes);
    if (emit) {
        if (fwrite(mem + CODE, 1, bytes, stdout) != (size_t)bytes || fflush(stdout))
            fail("cannot write machine code");
        return 0;
    }
    uint64_t result = invoke(cpu, run, mem, (struct kvm_regs){ .rip = CODE, .rdi = a, .rsi = b });
    printf("%" PRIu64 "\n", result);
    return 0;
}
