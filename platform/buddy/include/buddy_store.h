#ifndef BUDDY_STORE_H
#define BUDDY_STORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct BuddyBlocksStore BuddyBlocksStore;

typedef struct BuddyBlocksProfileStats {
    uint64_t allocator_ns;
    uint64_t allocator_ops;
    uint64_t hash_ns;
    uint64_t hash_ops;
    uint64_t tree_read_ns;
    uint64_t tree_read_ops;
    uint64_t payload_read_ns;
    uint64_t payload_read_ops;
    uint64_t tree_write_ns;
    uint64_t tree_write_ops;
    uint64_t payload_write_ns;
    uint64_t payload_write_ops;
    uint64_t header_write_ns;
    uint64_t header_write_ops;
} BuddyBlocksProfileStats;

enum BuddyBlocksStatus {
    BUDDY_OK = 0,
    BUDDY_INVALID_BLOCK_SIZE = 1,
    BUDDY_NOT_FOUND = 2,
    BUDDY_INTEGRITY_ERROR = 3,
    BUDDY_IO_ERROR = 4,
    BUDDY_NOT_IMPLEMENTED = 5,
};

int buddy_store_open(const char *path, uint64_t initial_megabytes, BuddyBlocksStore **out_store);
void buddy_store_close(BuddyBlocksStore *store);
int buddy_store_put(BuddyBlocksStore *store, const uint8_t *block, size_t block_size, uint8_t out_sha256[32]);
int buddy_store_flush(BuddyBlocksStore *store);
int buddy_store_get(BuddyBlocksStore *store, const uint8_t sha256[32], uint8_t **out_block, size_t *out_size);
int buddy_store_delete(BuddyBlocksStore *store, const uint8_t sha256[32]);
int buddy_store_has(BuddyBlocksStore *store, const uint8_t sha256[32], bool *out_has);
int buddy_store_grow(BuddyBlocksStore *store, uint64_t additional_megabytes);
int buddy_store_profile_enable(BuddyBlocksStore *store, bool enabled);
int buddy_store_profile_reset(BuddyBlocksStore *store);
int buddy_store_profile_snapshot(BuddyBlocksStore *store, BuddyBlocksProfileStats *out_stats);
void buddy_buffer_free(uint8_t *buffer);

#endif
