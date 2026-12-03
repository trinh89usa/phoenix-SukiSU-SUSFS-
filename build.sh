#!/usr/bin/env bash
set -e

WORKDIR=$(pwd)
KERNEL_DIR="$WORKDIR/kernel"
CLANG_DIR="$WORKDIR/clang"
AK3_DIR="$WORKDIR/AnyKernel3"
DEFCONFIG="phoenix_defconfig"

P="https"
GH="$P://github.com"
GH_RAW="$P://://githubusercontent.com"
GL="$P://gitlab.com"

echo ">>> 1. Dang tai source kernel phoenix-r-oss..."
git clone --depth=1 -b phoenix-r-oss "$GH/MiCode/Xiaomi_Kernel_OpenSource.git" "$KERNEL_DIR"

echo ">>> 2. Dang tai Toolchain Proton Clang..."
git clone --depth=1 "$GH/kdrag0n/proton-clang.git" "$CLANG_DIR"
rm -f "$CLANG_DIR/bin/as"

echo ">>> 3. Dang tich hop SukiSU-Nova (nhanh builtin)..."
cd "$KERNEL_DIR"
curl -LSs "$GH_RAW/SukiSU-Nova/SukiSU-Nova/builtin/kernel/setup.sh" | bash -s builtin

echo ">>> 4. Dang tai va ap dung SUSFS 4.14..."
git clone --depth=1 -b kernel-4.14 "$GL/simonpunk/susfs4ksu.git" "$WORKDIR/susfs4ksu"
cp "$WORKDIR/susfs4ksu/kernel_patches/fs/"* "$KERNEL_DIR/fs/"
cp "$WORKDIR/susfs4ksu/kernel_patches/include/linux/"* "$KERNEL_DIR/include/linux/"
patch -p1 --fuzz=3 < "$WORKDIR/susfs4ksu/kernel_patches/50_add_susfs_in_kernel-4.14.patch" || true

echo ">>> 4b. Dang gan Manual Hooks va fix loi bien dich bang Python..."
python3 - << 'PYEOF'
import re

def inject(path, pattern, replacement, label):
    with open(path, 'r', encoding='utf-8', errors='ignore') as f:
        content = f.read()
    new_content, count = re.subn(pattern, replacement, content, count=1)
    if count == 0:
        print(f"CANH BAO: Khong tim thay diem chen {label} trong {path}")
    else:
        print(f"OK: Da xu ly {label} trong {path}")
        with open(path, 'w', encoding='utf-8') as f:
            f.write(new_content)

# Fix 1: Unsupported NR_CPUS for lb tracepoint trong include/trace/events/sched.h
inject(
    "include/trace/events/sched.h",
    r'#error\s+"Unsupported NR_CPUS for lb tracepoint\."',
    '// #error "Unsupported NR_CPUS for lb tracepoint."',
    "fix_nr_cpus"
)

# Fix 2: Boc #ifdef CONFIG_NO_HZ_COMMON quanh nohz_flags trong kernel/sched/core.c
inject(
    "kernel/sched/core.c",
    r'(\s*if\s*\(\s*!test_and_set_bit\s*\(\s*NOHZ_BALANCE_KICK\s*,\s*nohz_flags\s*\(\s*cpu\s*\)\s*\)\s*\)\s*[^\n]+)',
    '\n#ifdef CONFIG_NO_HZ_COMMON\\1\n#endif',
    "fix_nohz_flags"
)

# 1. fs/exec.c
inject(
    "fs/exec.c",
    r"(int\s+do_execve\s*\(\s*struct\s+filename\s*\*\s*filename\s*,[\s\S]*?int\s+flags\s*=\s*0\s*;)",
    """#ifdef CONFIG_KSU
extern bool ksu_execveat_hook __read_mostly;
extern int ksu_handle_execveat(int *fd, struct filename **filename_ptr, void *argv, void *envp, int *flags);
extern int ksu_handle_execveat_sucompat(int *fd, struct filename **filename_ptr, void *argv, void *envp, int *flags);
#endif
\\1
#ifdef CONFIG_KSU
if (unlikely(ksu_execveat_hook))
ksu_handle_execveat((int *)AT_FDCWD, &filename, &argv, &envp, &flags);
else
ksu_handle_execveat_sucompat((int *)AT_FDCWD, &filename, NULL, NULL, NULL);
#endif""",
    "do_execve"
)

# 2. fs/open.c
inject(
    "fs/open.c",
    r"(long\s+do_faccessat\s*\(\s*int\s+dfd\s*,[\s\S]*?unsigned\s+int\s+lookup_flags\s*=\s*LOOKUP_FOLLOW\s*;)",
    """#ifdef CONFIG_KSU
extern int ksu_handle_faccessat(int *dfd, const char __user **filename_user, int *mode, int *flags);
#endif
\\1
#ifdef CONFIG_KSU
ksu_handle_faccessat(&dfd, &filename, &mode, NULL);
#endif""",
    "do_faccessat"
)

# 3. fs/read_write.c
inject(
    "fs/read_write.c",
    r"(ssize_t\s+vfs_read\s*\(\s*struct\s+file\s*\*\s*file\s*,[\s\S]*?ssize_t\s+ret\s*;)",
    """#ifdef CONFIG_KSU
extern bool ksu_vfs_read_hook __read_mostly;
extern int ksu_handle_vfs_read(struct file **file_ptr, char __user **buf_ptr, size_t *count_ptr, loff_t **pos);
#endif
\\1
#ifdef CONFIG_KSU
if (unlikely(ksu_vfs_read_hook))
ksu_handle_vfs_read(&file, &buf, &count, &pos);
#endif""",
    "vfs_read"
)

# 4. fs/stat.c
inject(
    "fs/stat.c",
    r"(int\s+vfs_statx\s*\(\s*int\s+dfd\s*,[\s\S]*?unsigned\s+int\s+lookup_flags\s*=\s*LOOKUP_FOLLOW\s*\|\s*LOOKUP_AUTOMOUNT\s*;)",
    """#ifdef CONFIG_KSU
extern int ksu_handle_stat(int *dfd, const char __user **filename_user, int *flags);
#endif
\\1
#ifdef CONFIG_KSU
ksu_handle_stat(&dfd, &filename, &flags);
#endif""",
    "vfs_statx"
)

# 5. drivers/input/input.c
inject(
    "drivers/input/input.c",
    r"(static\s+void\s+input_handle_event\s*\(\s*struct\s+input_dev\s*\*\s*dev\s*,[\s\S]*?int\s+disposition\s*=\s*input_get_disposition\s*\([^;]+;\s*)",
    """#ifdef CONFIG_KSU
extern bool ksu_input_hook __read_mostly;
extern int ksu_handle_input_handle_event(unsigned int *type, unsigned int *code, int *value);
#endif
\\1
#ifdef CONFIG_KSU
if (unlikely(ksu_input_hook))
ksu_handle_input_handle_event(&type, &code, &value);
#endif
""",
    "input_handle_event"
)
PYEOF

echo ">>> 5. Dang cap nhat cau hinh defconfig..."
CONFIG_FILE="arch/arm64/configs/$DEFCONFIG"
cat <<EOF >> "$CONFIG_FILE"
CONFIG_NR_CPUS=8
CONFIG_NO_HZ_COMMON=y
CONFIG_NO_HZ_IDLE=y
CONFIG_KSU=y
CONFIG_KSU_SUSFS=y
CONFIG_KSU_SUSFS_HAS_MAGIC_MOUNT=y
CONFIG_KSU_SUSFS_SUS_PATH=y
CONFIG_KSU_SUSFS_SUS_MOUNT=y
CONFIG_KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT=y
CONFIG_KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT=y
CONFIG_KSU_SUSFS_SUS_KSTAT=y
CONFIG_KSU_SUSFS_TRY_UMOUNT=y
CONFIG_KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT=y
CONFIG_KSU_SUSFS_SPOOF_UNAME=y
CONFIG_KSU_SUSFS_ENABLE_LOG=y
CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y
CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y
CONFIG_KSU_SUSFS_OPEN_REDIRECT=y
CONFIG_KPM=y
CONFIG_KALLSYMS=y
CONFIG_KALLSYMS_ALL=y
EOF

echo ">>> 6. Bat dau bien dich Kernel..."
export PATH="$CLANG_DIR/bin:$PATH"
export ARCH=arm64
export SUBARCH=arm64

make O=out ARCH=arm64 "$DEFCONFIG"
make -j$(nproc --all) O=out \
    ARCH=arm64 \
    CC="clang -fintegrated-as" \
    AS=llvm-as \
    CLANG_TRIPLE=aarch64-linux-gnu- \
    CROSS_COMPILE=aarch64-linux-gnu- \
    CROSS_COMPILE_ARM32=arm-linux-gnueabi- \
    LD=ld.lld \
    AR=llvm-ar \
    NM=llvm-nm \
    OBJCOPY=llvm-objcopy \
    OBJDUMP=llvm-objdump \
    STRIP=llvm-strip

echo ">>> 7. Dang dong goi AnyKernel3..."
IMAGE_GZ_DTB="$KERNEL_DIR/out/arch/arm64/boot/Image.gz-dtb"
DTBO_IMG="$KERNEL_DIR/out/arch/arm64/boot/dtbo.img"

if [ ! -f "$IMAGE_GZ_DTB" ]; then
    echo "LOI: Bien dich that bai, khong tim thay Image.gz-dtb!"
    exit 1
fi

git clone --depth=1 "$GH/osm0sis/AnyKernel3.git" "$AK3_DIR"
cp "$IMAGE_GZ_DTB" "$AK3_DIR/"
[ -f "$DTBO_IMG" ] && cp "$DTBO_IMG" "$AK3_DIR/"

cd "$AK3_DIR"
sed -i 's/do.devicecheck=1/do.devicecheck=0/g' anykernel.sh
sed -i 's|BLOCK=/dev/block/platform/omap/omap_hsmmc.0/by-name/boot;|BLOCK=/dev/block/bootdevice/by-name/boot;|g' anykernel.sh

ZIP_NAME="SukiSU-SUSFS-Phoenix-MIUI12.5-$(date +%Y%m%d-%H%M).zip"
zip -r9 "$WORKDIR/$ZIP_NAME" * -x .git README.md *placeholder
echo ">>> HOAN TAT! File flash nam tai: $WORKDIR/$ZIP_NAME"
