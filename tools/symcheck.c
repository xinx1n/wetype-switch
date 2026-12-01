#include <fcntl.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static const void *pointer_for_vmaddr(const struct mach_header_64 *header,
                                      uint64_t vmaddr) {
    const struct load_command *command =
        (const struct load_command *)((const char *)header + sizeof(*header));
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (command->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *segment =
                (const struct segment_command_64 *)command;
            if (vmaddr >= segment->vmaddr &&
                vmaddr < segment->vmaddr + segment->vmsize) {
                return (const char *)header + segment->fileoff +
                       (vmaddr - segment->vmaddr);
            }
        }
        command =
            (const struct load_command *)((const char *)command + command->cmdsize);
    }
    return NULL;
}

static uintptr_t find_symbol_impl(const struct mach_header_64 *header,
                                  const char *name, int prefix) {
    if (header == NULL || header->magic != MH_MAGIC_64) {
        return 0;
    }

    const struct symtab_command *symtab = NULL;
    const struct load_command *command =
        (const struct load_command *)((const char *)header + sizeof(*header));
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (command->cmd == LC_SYMTAB) {
            symtab = (const struct symtab_command *)command;
            break;
        }
        command =
            (const struct load_command *)((const char *)command + command->cmdsize);
    }
    if (symtab == NULL) {
        return 0;
    }

    /*
     * This is a file-backed parser: LC_SYMTAB offsets are relative to the
     * Mach-O slice, so the in-file pointer is header + offset.  The injected
     * dylib uses a different formula because dyld maps __LINKEDIT at its
     * vmaddr, not at the file offset.
     */
    const struct nlist_64 *symbols =
        (const struct nlist_64 *)((const char *)header + symtab->symoff);
    const char *strings = (const char *)header + symtab->stroff;
    if (symbols == NULL || strings == NULL) {
        return 0;
    }

    for (uint32_t i = 0; i < symtab->nsyms; i++) {
        uint32_t index = symbols[i].n_un.n_strx;
        if (index == 0 || index >= symtab->strsize) {
            continue;
        }
        if ((prefix && strncmp(strings + index, name, strlen(name)) == 0) ||
            (!prefix && strcmp(strings + index, name) == 0)) {
            return (uintptr_t)(symbols[i].n_value);
        }
    }
    return 0;
}

static uintptr_t find_symbol(const struct mach_header_64 *header,
                             const char *name) {
    return find_symbol_impl(header, name, 0);
}

static uintptr_t find_symbol_prefix(const struct mach_header_64 *header,
                                    const char *name) {
    return find_symbol_impl(header, name, 1);
}

static const struct mach_header_64 *pick_arm64_slice(
    const void *base, size_t size) {
    const struct mach_header_64 *thin =
        (const struct mach_header_64 *)base;
    if (thin->magic == MH_MAGIC_64 || thin->magic == MH_CIGAM_64) {
        return thin;
    }

    const struct fat_header *fat = (const struct fat_header *)base;
    if (fat->magic != FAT_MAGIC && fat->magic != FAT_CIGAM) {
        return NULL;
    }
    int swap = (fat->magic == FAT_CIGAM);
    uint32_t count = swap ? __builtin_bswap32(fat->nfat_arch) : fat->nfat_arch;
    const struct fat_arch *arch =
        (const struct fat_arch *)((const char *)base + sizeof(*fat));
    for (uint32_t i = 0; i < count; i++) {
        uint32_t cputype = swap ? __builtin_bswap32(arch[i].cputype)
                                : arch[i].cputype;
        uint32_t offset = swap ? __builtin_bswap32(arch[i].offset)
                               : arch[i].offset;
        if (cputype == CPU_TYPE_ARM64) {
            if (offset >= size) {
                return NULL;
            }
            return (const struct mach_header_64 *)((const char *)base + offset);
        }
    }
    return NULL;
}

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "usage: %s /path/to/WeType\n", argv[0]);
        return 2;
    }

    int fd = open(argv[1], O_RDONLY);
    if (fd < 0) {
        perror("open");
        return 2;
    }
    struct stat st;
    if (fstat(fd, &st) != 0) {
        perror("fstat");
        return 2;
    }
    void *base = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (base == MAP_FAILED) {
        perror("mmap");
        return 2;
    }

    const struct mach_header_64 *header =
        pick_arm64_slice(base, (size_t)st.st_size);
    if (header == NULL) {
        fprintf(stderr, "no arm64 slice found\n");
        return 1;
    }

    uintptr_t setting = find_symbol(
        header, "_$s6WeType1GV7settingAA13GlobalSettingCvpZ");
    uintptr_t offset = find_symbol(
        header, "_$s6WeType13GlobalSettingC11isASCIIModeSbvpWvd");
    uintptr_t session_offset = find_symbol_prefix(
        header, "_$s6WeType15InputControllerC8_session");
    uintptr_t session_id_offset = find_symbol(
        header, "_$s6WeType12InputSessionC9sessionIDSuvpWvd");

    printf("setting_address=0x%lx\n", (unsigned long)setting);
    printf("ascii_offset_address=0x%lx\n", (unsigned long)offset);
    printf("session_offset_address=0x%lx\n", (unsigned long)session_offset);
    printf("session_id_offset_address=0x%lx\n",
           (unsigned long)session_id_offset);
    if (offset != 0) {
        const void *pointer = pointer_for_vmaddr(header, offset);
        if (pointer != NULL) {
            uint32_t value = *(const uint32_t *)pointer;
            printf("ascii_offset=%u (0x%x)\n", value, value);
        }
    }
    if (session_offset != 0) {
        const void *pointer = pointer_for_vmaddr(header, session_offset);
        if (pointer != NULL) {
            uint32_t value = *(const uint32_t *)pointer;
            printf("session_offset=%u (0x%x)\n", value, value);
        }
    }
    if (session_id_offset != 0) {
        const void *pointer = pointer_for_vmaddr(header, session_id_offset);
        if (pointer != NULL) {
            uint32_t value = *(const uint32_t *)pointer;
            printf("session_id_offset=%u (0x%x)\n", value, value);
        }
    }

    munmap(base, (size_t)st.st_size);
    close(fd);
    return (setting != 0 && offset != 0 && session_offset != 0 &&
            session_id_offset != 0)
               ? 0
               : 1;
}
