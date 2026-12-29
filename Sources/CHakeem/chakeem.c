#include "chakeem.h"
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/vnode.h>
#include <unistd.h>

static int is_precious(const char *name, const char *const *list) {
    if (!list) return 0;
    const char *dot = strrchr(name, '.');
    if (!dot || !dot[1]) return 0;
    for (; *list; list++) if (strcasecmp(dot + 1, *list) == 0) return 1;
    return 0;
}

void hk_stay_local(void) {
    setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF);
}

#define TAKE(var) do { memcpy(&(var), p, sizeof(var)); p += sizeof(var); } while (0)

void hk_list_dir(const char *path, int32_t want_private, const char *const *precious,
                 hk_dir_info *out, hk_dir_cb subfolder, void *ctx) {
    memset(out, 0, sizeof *out);
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return;
    out->complete = 1;
    struct attrlist want;
    memset(&want, 0, sizeof want);
    want.bitmapcount = ATTR_BIT_MAP_COUNT;
    want.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_ERROR | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME;
    want.dirattr = ATTR_DIR_MOUNTSTATUS;
    want.fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE;
    want.forkattr = want_private ? ATTR_CMNEXT_PRIVATESIZE : 0;
    enum { SIZE = 128 * 1024 };
    char *buf = malloc(SIZE);
    if (!buf) { out->complete = 0; close(fd); return; }
    for (;;) {
        int count = getattrlistbulk(fd, &want, buf, SIZE, FSOPT_ATTR_CMN_EXTENDED);
        if (count < 0) { out->complete = 0; break; }
        if (count == 0) break;
        char *entry = buf;
        for (int i = 0; i < count; i++) {
            char *p = entry;
            uint32_t length; TAKE(length);
            attribute_set_t got; TAKE(got);
            uint32_t error = 0;
            if (got.commonattr & ATTR_CMN_ERROR) TAKE(error);
            const char *name = "";
            if (got.commonattr & ATTR_CMN_NAME) {
                attrreference_t ref; char *base = p; TAKE(ref);
                name = base + ref.attr_dataoffset;
            }
            fsobj_type_t type = VNON;
            if (got.commonattr & ATTR_CMN_OBJTYPE) TAKE(type);
            struct timespec modified = {0, 0};
            if (got.commonattr & ATTR_CMN_MODTIME) TAKE(modified);
            entry += length;
            if (error || !*name || type == VNON) { out->complete = 0; continue; }
            int git = strcmp(name, ".git") == 0;
            if (git) out->has_git = 1;
            if (type == VDIR) {
                uint32_t mount = 0;
                if (got.dirattr & ATTR_DIR_MOUNTSTATUS) TAKE(mount);
                if (mount & DIR_MNTSTATUS_MNTPOINT) { out->complete = 0; continue; }
                if (subfolder) subfolder(name, modified.tv_sec, ctx);
                continue;
            }
            if (is_precious(name, precious)) out->precious++;
            if (strcmp(name, ".DS_Store") != 0 && modified.tv_sec > out->newest_mtime) out->newest_mtime = modified.tv_sec;
            if (type != VREG) continue;
            out->files++;
            uint32_t links = 1; off_t disk = 0, own = -1;
            if (got.fileattr & ATTR_FILE_LINKCOUNT) TAKE(links);
            if (got.fileattr & ATTR_FILE_ALLOCSIZE) TAKE(disk);
            if (got.forkattr & ATTR_CMNEXT_PRIVATESIZE) TAKE(own);
            if (links > 1) continue;              // another name keeps the data alive
            out->disk_bytes += disk;
            out->private_bytes += own >= 0 ? own : disk;   // not APFS: everything is private
        }
    }
    free(buf);
    close(fd);
}

static void report_args(int32_t pid, hk_proc_cb cb, void *ctx) {
    int mib[] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size <= sizeof(int)) return;
    char *buf = malloc(size + 1);
    if (!buf) return;
    if (sysctl(mib, 3, buf, &size, NULL, 0) == 0 && size > sizeof(int)) {
        buf[size] = 0;
        int argc;
        memcpy(&argc, buf, sizeof argc);
        char *p = buf + sizeof argc, *end = buf + size;
        p += strlen(p);                       // executable path
        while (p < end && *p == 0) p++;       // padding
        char joined[4096];
        size_t used = 0;
        for (int i = 0; i < argc && p < end; i++) {
            size_t n = strlen(p);
            if (used + n + 2 < sizeof joined) {
                if (used) joined[used++] = ' ';
                memcpy(joined + used, p, n);
                used += n;
            } else if (used + 2 < sizeof joined) { // long classpath: keep what fits
                size_t room = sizeof joined - used - 2;
                joined[used++] = ' ';
                memcpy(joined + used, p, room < n ? room : n);
                used += room < n ? room : n;
            }
            p += n + 1;
        }
        // The main class of a Java tool comes after its classpath, so report the last arguments too.
        joined[used] = 0;
        if (used) cb(pid, HK_PROC_ARGS, joined, ctx);
        p = buf + sizeof argc; p += strlen(p);
        while (p < end && *p == 0) p++;
        for (int i = 0; i < argc && p < end; i++) {
            size_t n = strlen(p);
            if (n < 200) cb(pid, HK_PROC_ARGS, p, ctx);
            p += n + 1;
        }
    }
    free(buf);
}

int32_t hk_proc_each(hk_proc_cb cb, void *ctx) {
    int bytes = proc_listpids(PROC_UID_ONLY, getuid(), NULL, 0);
    if (bytes <= 0) return 0;
    bytes += 256 * (int)sizeof(pid_t);
    pid_t *pids = malloc(bytes);
    if (!pids) return 0;
    bytes = proc_listpids(PROC_UID_ONLY, getuid(), pids, bytes);
    int count = bytes / (int)sizeof(pid_t), seen = 0;
    for (int i = 0; i < count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;
        char exe[PROC_PIDPATHINFO_MAXSIZE];
        if (proc_pidpath(pid, exe, sizeof exe) > 0) cb(pid, HK_PROC_EXE, exe, ctx);
        struct proc_vnodepathinfo vn;
        if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vn, sizeof vn) == sizeof vn) {
            seen++;
            if (vn.pvi_cdir.vip_path[0]) cb(pid, HK_PROC_CWD, vn.pvi_cdir.vip_path, ctx);
        }
        report_args(pid, cb, ctx);
        int need = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
        if (need <= 0) continue;
        need += 32 * (int)PROC_PIDLISTFD_SIZE;
        struct proc_fdinfo *fds = malloc(need);
        if (!fds) continue;
        int got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, need);
        for (int f = 0; f < got / (int)PROC_PIDLISTFD_SIZE; f++) {
            if (fds[f].proc_fdtype != PROX_FDTYPE_VNODE) continue;
            struct vnode_fdinfowithpath info;
            if (proc_pidfdinfo(pid, fds[f].proc_fd, PROC_PIDFDVNODEPATHINFO, &info, sizeof info) == sizeof info
                && info.pvip.vip_path[0]) cb(pid, HK_PROC_FILE, info.pvip.vip_path, ctx);
        }
        free(fds);
    }
    free(pids);
    return seen;
}

int32_t hk_proc_usage(int32_t pid, int64_t *footprint, double *cpu_seconds, double *age_seconds) {
    struct rusage_info_v4 r;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&r) != 0) return -1;
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) mach_timebase_info(&tb);
    double tick = (double)tb.numer / tb.denom / 1e9;
    *footprint = (int64_t)r.ri_phys_footprint;
    *cpu_seconds = (double)(r.ri_user_time + r.ri_system_time) * tick;
    *age_seconds = (double)(mach_absolute_time() - r.ri_proc_start_abstime) * tick;
    return 0;
}
