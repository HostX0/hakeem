#pragma once
#include <stdint.h>
#include <sys/types.h>

typedef struct {
    int64_t private_bytes;  // what deleting the files here really gives back (APFS clones excluded)
    int64_t disk_bytes;     // size on paper, clones included
    int64_t newest_mtime;   // newest change of any file here, seconds since 1970
    int64_t files;
    int32_t precious;       // files whose extension is in the given list
    int32_t has_git;        // a .git entry exists here
    int32_t complete;       // 0 when anything could not be read
} hk_dir_info;

typedef void (*hk_dir_cb)(const char *name, int64_t mtime, void *ctx);

/// Reads one folder in bulk, without following links. `subfolder` is called for each real folder inside
/// (mounted disks are left out). `precious` is a NULL-terminated list of extensions or NULL.
/// Private sizes cost more, so they are read only when asked for.
void hk_list_dir(const char *path, int32_t want_private, const char *const *precious,
                 hk_dir_info *out, hk_dir_cb subfolder, void *ctx);

/// Never download files that live only in the cloud just because we look at their folder.
void hk_stay_local(void);

enum { HK_PROC_EXE = 0, HK_PROC_CWD = 1, HK_PROC_FILE = 2, HK_PROC_ARGS = 3 };
typedef void (*hk_proc_cb)(int32_t pid, int32_t kind, const char *value, void *ctx);

/// Reports executable, working folder, open files and arguments of the current user's processes.
/// Returns how many processes could be inspected.
int32_t hk_proc_each(hk_proc_cb cb, void *ctx);

/// Memory footprint in bytes and CPU time in seconds. Returns 0 on success.
int32_t hk_proc_usage(int32_t pid, int64_t *footprint, double *cpu_seconds, double *age_seconds);

typedef struct { int64_t size, mtime; uint64_t inode; } hk_file;
typedef void (*hk_file_cb)(const char *path, const hk_file *file, void *ctx);
/// Reports ordinary files of the current user of at least `minimum` bytes that have been left alone since
/// `before`. Compressed, locked, cloud-only and hard-linked files are left out, and links are not followed.
void hk_each_file(const char *root, int64_t minimum, int64_t before, hk_file_cb cb, void *ctx);

/// Where the first block of a file sits on the disk. Two files with the same place already share their data.
/// Returns -1 when it cannot be told.
int64_t hk_first_block(const char *path);

/// Makes `copy` share its data with `keep` when both hold exactly the same bytes. Name, dates, permissions and
/// attributes of `copy` stay as they are. Returns 1 when joined, 0 when the contents differ, -1 when `copy` was
/// left alone for any other reason (it changed meanwhile, another disk, no permission).
/// `freed` receives what the join really gives back: data of `copy` that nothing else was sharing.
int32_t hk_join(const char *keep, const char *copy, const hk_file *seen, int64_t *freed);
