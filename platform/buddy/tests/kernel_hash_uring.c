#define _GNU_SOURCE
#include <errno.h>
#include <linux/if_alg.h>
#include <liburing.h>
#include <netinet/in.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define DIGEST_BYTES 32
#define MAX_LANES 512
#define MAX_RING_ENTRIES (MAX_LANES * 2)

struct kernel_hasher {
    int alg_fd;
    int *lane_fds;
    size_t lane_count;
    struct io_uring ring;
    int ring_ready;
};

void *buddy_kernel_hasher_create(size_t lane_count) {
    if (lane_count == 0 || lane_count > MAX_LANES) {
        errno = EINVAL;
        return NULL;
    }
    struct kernel_hasher *hasher = calloc(1, sizeof(*hasher));
    if (!hasher) return NULL;
    hasher->alg_fd = -1;
    hasher->lane_count = lane_count;
    hasher->lane_fds = malloc(lane_count * sizeof(*hasher->lane_fds));
    if (!hasher->lane_fds) goto fail;
    for (size_t i = 0; i < lane_count; ++i) hasher->lane_fds[i] = -1;

    hasher->alg_fd = socket(AF_ALG, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
    if (hasher->alg_fd < 0) goto fail;

    struct sockaddr_alg address = {0};
    address.salg_family = AF_ALG;
    memcpy(address.salg_type, "hash", sizeof("hash"));
    memcpy(address.salg_name, "sha256", sizeof("sha256"));
    if (bind(hasher->alg_fd, (struct sockaddr *)&address, sizeof(address)) != 0)
        goto fail;

    for (size_t i = 0; i < lane_count; ++i) {
        hasher->lane_fds[i] = accept4(hasher->alg_fd, NULL, NULL, SOCK_CLOEXEC);
        if (hasher->lane_fds[i] < 0) goto fail;
    }

    int rc = io_uring_queue_init((unsigned)(lane_count * 2), &hasher->ring, 0);
    if (rc < 0) {
        errno = -rc;
        goto fail;
    }
    hasher->ring_ready = 1;
    return hasher;

fail:
    if (hasher->ring_ready) io_uring_queue_exit(&hasher->ring);
    if (hasher->lane_fds) {
        for (size_t i = 0; i < lane_count; ++i)
            if (hasher->lane_fds[i] >= 0) close(hasher->lane_fds[i]);
    }
    if (hasher->alg_fd >= 0) close(hasher->alg_fd);
    free(hasher->lane_fds);
    free(hasher);
    return NULL;
}

void buddy_kernel_hasher_destroy(void *opaque) {
    struct kernel_hasher *hasher = opaque;
    if (!hasher) return;
    if (hasher->ring_ready) io_uring_queue_exit(&hasher->ring);
    for (size_t i = 0; i < hasher->lane_count; ++i)
        if (hasher->lane_fds[i] >= 0) close(hasher->lane_fds[i]);
    if (hasher->alg_fd >= 0) close(hasher->alg_fd);
    free(hasher->lane_fds);
    free(hasher);
}

/*
 * Hash independent fixed-size buffers with the kernel Crypto API (AF_ALG).
 * io_uring submits one linked SEND/RECV pair per lane; each lane owns an
 * accepted AF_ALG operation socket, so independent hashes cannot interleave.
 */
int buddy_kernel_sha256_uring(void *opaque, const uint8_t *blocks,
                              size_t block_size, size_t block_count,
                              uint8_t *digests) {
    struct kernel_hasher *hasher = opaque;
    if (!hasher || block_size == 0) return -EINVAL;

    for (size_t base = 0; base < block_count; base += hasher->lane_count) {
        size_t jobs = block_count - base;
        if (jobs > hasher->lane_count) jobs = hasher->lane_count;

        for (size_t lane = 0; lane < jobs; ++lane) {
            size_t index = base + lane;
            struct io_uring_sqe *send_sqe = io_uring_get_sqe(&hasher->ring);
            struct io_uring_sqe *recv_sqe = io_uring_get_sqe(&hasher->ring);
            if (!send_sqe || !recv_sqe) return -EIO;

            io_uring_prep_send(send_sqe, hasher->lane_fds[lane],
                               blocks + index * block_size, block_size, 0);
            send_sqe->flags |= IOSQE_IO_LINK;
            io_uring_sqe_set_data64(send_sqe, (uint64_t)index * 2);

            io_uring_prep_recv(recv_sqe, hasher->lane_fds[lane],
                               digests + index * DIGEST_BYTES, DIGEST_BYTES, 0);
            io_uring_sqe_set_data64(recv_sqe, (uint64_t)index * 2 + 1);
        }

        int rc = io_uring_submit(&hasher->ring);
        if (rc != (int)(jobs * 2)) {
            return rc < 0 ? rc : -EIO;
        }

        size_t completions = 0;
        while (completions < jobs * 2) {
            struct io_uring_cqe *batch[MAX_RING_ENTRIES];
            unsigned ready = io_uring_peek_batch_cqe(&hasher->ring, batch,
                                                    (unsigned)(hasher->lane_count * 2));
            if (ready == 0) {
                struct io_uring_cqe *first = NULL;
                int wait_rc = io_uring_wait_cqes(&hasher->ring, &first, 1, NULL, NULL);
                if (wait_rc < 0) return wait_rc;
                continue;
            }

            for (unsigned i = 0; i < ready; ++i) {
                uint64_t tag = io_uring_cqe_get_data64(batch[i]);
                int op_result = batch[i]->res;
                if (op_result < 0) return op_result;
                if ((tag & 1) == 0 && (size_t)op_result != block_size) return -EIO;
                if ((tag & 1) != 0 && op_result != DIGEST_BYTES) return -EIO;
            }
            io_uring_cq_advance(&hasher->ring, ready);
            completions += ready;
        }
    }

    return 0;
}
