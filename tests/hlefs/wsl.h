// WSL host for the read-only NXNative FS test. No guest loader, VM or save API.
#pragma once
#define C2_SPAN(id,addr,len) ((void)0)  // standalone FS fixture has no host sampler
#define _GNU_SOURCE
#include <errno.h>
#include <inttypes.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef uint32_t Result;
#define RES_OK 0u
#define RES_FAIL 0x2A2u
#define DM_GAME_ID "0100F3100DA46000"
#define DM_GAME_PROGRAM_ID UINT64_C(0x0100F3100DA46000)
#define HLE_FORCE(symbol, reason, type, name, ...) static type name(__VA_ARGS__)
#define LOG(...) ((void)0)
#define die(...) do { fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); exit(2); } while (0)

static const struct { int fs; } g_flag = {0};
static const uint64_t g_t0_ns = 0;
static uint64_t now_ns(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}
static void *guest_sym(const char *symbol) { (void)symbol; return NULL; }
static void dm_thread_service_request(void) {}
static void dm_guest_write_prepare(void *buffer, size_t n) { (void)buffer; (void)n; }

// This test has no VM diagnostics or case-aliased physical files. Fail if reached.
typedef uintptr_t vm_address_t, vm_size_t;
typedef int mach_msg_type_number_t, kern_return_t;
#ifndef __APPLE__
typedef int mach_port_t;
#endif
typedef struct { int protection; } vm_region_basic_info_data_64_t;
#define VM_REGION_BASIC_INFO_COUNT_64 0
#define MACH_PORT_NULL 0
#define vm_region_64(...) (abort(), -1)
#define getxattr(...) (abort(), -1)
#define setxattr(...) (abort(), -1)
#define removexattr(...) (abort(), -1)
#ifndef ENOATTR
#define ENOATTR ENODATA
#endif
#define clock_gettime_nsec_np(clock) now_ns()
#define clonefile(...) (abort(), -1)
#define renamex_np(...) (abort(), -1)
#define dm_control_read(...) (abort(), -1)
#define dm_game_imports(...) (abort(), 0)
