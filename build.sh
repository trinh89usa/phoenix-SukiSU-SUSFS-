#!/usr/bin/env bash
set -e

WORKDIR=$(pwd)
KERNEL_DIR="$WORKDIR/kernel"
CLANG_DIR="$WORKDIR/clang"
AK3_DIR="$WORKDIR/AnyKernel3"

P="https"
GH="$P://github.com"
GL="$P://gitlab.com"

echo ">>> 1. Dang tai source kernel phoenix-r-oss..."
git clone --depth=1 -b phoenix-r-oss "$GH/MiCode/Xiaomi_Kernel_OpenSource.git" "$KERNEL_DIR"

echo ">>> 2. Dang tai Toolchain Proton Clang..."
git clone --depth=1 "$GH/kdrag0n/proton-clang.git" "$CLANG_DIR"
rm -f "$CLANG_DIR/bin/as"

echo ">>> 3. Dang tich hop truc tiep SukiSU-Nova (nhanh builtin)..."
cd "$KERNEL_DIR"
git clone --depth=1 -b builtin "$GH/SukiSU-Nova/SukiSU-Nova.git" "$WORKDIR/SukiSU-Nova"
cp -r "$WORKDIR/SukiSU-Nova/kernel" "$KERNEL_DIR/drivers/kernelsu"

# Fix loi 'linux/static_call.h' file not found tren kernel 4.14
if [ -f "drivers/kernelsu/kernel_includes.h" ]; then
    sed -i 's|#include <linux/static_call.h>|#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 10, 0)\n#include <linux/static_call.h>\n#endif|g' drivers/kernelsu/kernel_includes.h
fi

if ! grep -q "kernelsu/Kconfig" drivers/Kconfig; then
    sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' drivers/Kconfig
fi
if ! grep -q "kernelsu/" drivers/Makefile; then
    echo 'obj-$(CONFIG_KSU) += kernelsu/' >> drivers/Makefile
fi

cd "$WORKDIR/SukiSU-Nova"
KSU_VERSION=$(expr $(git rev-list --count HEAD) + 10200 2>/dev/null || echo 12000)
echo ">>> KSU_VERSION: $KSU_VERSION"
cd "$KERNEL_DIR"
sed -i "s/ccflags-y += -DKSU_VERSION=.*/ccflags-y += -DKSU_VERSION=$KSU_VERSION/" drivers/kernelsu/Makefile || true

echo ">>> 4. Dang tai va ap dung SUSFS 4.14..."
git clone --depth=1 -b kernel-4.14 "$GL/simonpunk/susfs4ksu.git" "$WORKDIR/susfs4ksu"
cp "$WORKDIR/susfs4ksu/kernel_patches/fs/"* "$KERNEL_DIR/fs/"
cp "$WORKDIR/susfs4ksu/kernel_patches/include/linux/"* "$KERNEL_DIR/include/linux/"
patch -p1 --fuzz=3 < "$WORKDIR/susfs4ksu/kernel_patches/50_add_susfs_in_kernel-4.14.patch" || true

# Khoi phuc fs/notify/fdinfo.c neu bi patch lech dong gay loi bien dich
git checkout -- fs/notify/fdinfo.c || true

echo ">>> 4b. Dang gan Manual Hooks cho SukiSU bang Python..."
python3 - << 'PYEOF'
import re

def inject(path, pattern, replacement, label):
    with open(path, 'r', encoding='utf-8', errors='ignore') as f:
        content = f.read()
    new_content, count = re.subn(pattern, replacement, content, count=1)
    if count == 0:
        print(f"CANH BAO: Khong tim thay diem chen {label} trong {path}")
        exit(1)
    else:
        print(f"OK: Da gan hook {label} vao {path}")
        with open(path, 'w', encoding='utf-8') as f:
            f.write(new_content)

# 1. fs/exec.c
inject(
    "fs/exec.c",
    r"(static\s+int\s+do_execveat_common\s*\(\s*int\s+fd\s*,\s*struct\s+filename\s*\*\s*filename\s*,[\s\S]*?\{)",
    """#ifdef CONFIG_KSU
extern bool ksu_execveat_hook __read_mostly;
extern int ksu_handle_execveat(int *fd, struct filename **filename_ptr, void *argv, void *envp, int *flags);
extern int ksu_handle_execveat_sucompat(int *fd, struct filename **filename_ptr, void *argv, void *envp, int *flags);
#endif
\\1
#ifdef CONFIG_KSU
if (unlikely(ksu_execveat_hook))
ksu_handle_execveat(&fd, &filename, &argv, &envp, &flags);
else
ksu_handle_execveat_sucompat(&fd, &filename, NULL, NULL, NULL);
#endif""",
    "do_execveat_common"
)

# 2. fs/open.c
with open("fs/open.c", "r", encoding="utf-8", errors="ignore") as f:
    open_c = f.read()

if re.search(r"long\s+do_faccessat\s*\(", open_c):
    inject(
        "fs/open.c",
        r"(long\s+do_faccessat\s*\(\s*int\s+dfd\s*,\s*const\s+char\s+__user\s*\*\s*filename\s*,\s*int\s+mode[\s\S]*?\{)",
        """#ifdef CONFIG_KSU
extern int ksu_handle_faccessat(int *dfd, const char __user **filename_user, int *mode, int *flags);
#endif
\\1
#ifdef CONFIG_KSU
ksu_handle_faccessat(&dfd, &filename, &mode, NULL);
#endif""",
        "do_faccessat"
    )
else:
    inject(
        "fs/open.c",
        r"(SYSCALL_DEFINE3\s*\(\s*faccessat\s*,\s*int\s*,\s*dfd\s*,\s*const\s+char\s+__user\s*\*\s*,\s*filename\s*,\s*int\s*,\s*mode\s*\)\s*\{)",
        """#ifdef CONFIG_KSU
extern int ksu_handle_faccessat(int *dfd, const char __user **filename_user, int *mode, int *flags);
#endif
\\1
#ifdef CONFIG_KSU
ksu_handle_faccessat(&dfd, &filename, &mode, NULL);
#endif""",
        "SYSCALL_DEFINE3(faccessat)"
    )

# 3. fs/read_write.c
inject(
    "fs/read_write.c",
    r"(ssize_t\s+vfs_read\s*\(\s*struct\s+file\s*\*\s*file\s*,\s*char\s+__user\s*\*\s*buf\s*,\s*size_t\s+count\s*,\s*loff_t\s*\*\s*pos\s*\)\s*\{)",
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
    r"(int\s+vfs_statx\s*\(\s*int\s+dfd\s*,\s*const\s+char\s+__user\s*\*\s*filename\s*,\s*int\s+flags\s*,[\s\S]*?\{)",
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
    r"(static\s+void\s+input_handle_event\s*\(\s*struct\s+input_dev\s*\*\s*dev\s*,\s*unsigned\s+int\s+type\s*,\s*unsigned\s+int\s+code\s*,\s*int\s+value\s*\)\s*\{)",
    """#ifdef CONFIG_KSU
extern bool ksu_input_hook __read_mostly;
extern int ksu_handle_input_handle_event(unsigned int *type, unsigned int *code, int *value);
#endif
\\1
#ifdef CONFIG_KSU
if (unlikely(ksu_input_hook))
ksu_handle_input_handle_event(&type, &code, &value);
#endif""",
    "input_handle_event"
)
PYEOF

echo ">>> 5. Tim va nap defconfig chuan cua POCO X2..."
export PATH="$CLANG_DIR/bin:$PATH"
export ARCH=arm64
export SUBARCH=arm64

FOUND_CFG=$(find arch/arm64/configs -type f -name "*phoenix*defconfig*" | sort | head -n 1)
if [ -z "$FOUND_CFG" ]; then
    FOUND_CFG=$(find arch/arm64/configs -type f -name "*sm7150*perf*defconfig*" | sort | head -n 1)
fi

DEFCONFIG="${FOUND_CFG#arch/arm64/configs/}"
make O=out ARCH=arm64 "$DEFCONFIG"

./scripts/config --file out/.config \
    -d MODVERSIONS \
    -d KPM \
    -d KSU_WITH_KPROBES \
    -e KSU \
    -e KSU_MANUAL_HOOK \
    -e KSU_SUSFS \
    -e KSU_SUSFS_HAS_MAGIC_MOUNT \
    -e KSU_SUSFS_SUS_PATH \
    -e KSU_SUSFS_SUS_MOUNT \
    -e KSU_SUSFS_AUTO_ADD_SUS_KSU_DEFAULT_MOUNT \
    -e KSU_SUSFS_AUTO_ADD_SUS_BIND_MOUNT \
    -e KSU_SUSFS_SUS_KSTAT \
    -e KSU_SUSFS_TRY_UMOUNT \
    -e KSU_SUSFS_AUTO_ADD_TRY_UMOUNT_FOR_BIND_MOUNT \
    -e KSU_SUSFS_SPOOF_UNAME \
    -e KSU_SUSFS_ENABLE_LOG \
    -e KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
    -e KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
    -e KSU_SUSFS_OPEN_REDIRECT \
    -e KALLSYMS \
    -e KALLSYMS_ALL

make O=out ARCH=arm64 olddefconfig

echo ">>> 6. Bat dau bien dich Kernel..."
make -j$(nproc --all) O=out \
    ARCH=arm64 \
    CC="clang -fintegrated-as" \
    AS=llvm-as \
    CLANG_TRIPLE=aarch64-linux-gnu- \
    CROSS_COMPILE=aarch64-linux-gnu- \
    CROSS_COMPILE_ARM32=arm-linux-gnueabi- \
    LD=ld.lld \
    AR=aarch64-linux-gnu-ar \
    NM=llvm-nm \
    OBJCOPY=llvm-objcopy \
    OBJDUMP=llvm-objdump \
    STRIP=llvm-strip

echo ">>> 7. Dang dong goi AnyKernel3..."
BOOT_DIR="$KERNEL_DIR/out/arch/arm64/boot"
git clone --depth=1 "$GH/osm0sis/AnyKernel3.git" "$AK3_DIR"

if [ -f "$BOOT_DIR/Image.gz" ]; then
    cp "$BOOT_DIR/Image.gz" "$AK3_DIR/"
elif [ -f "$BOOT_DIR/Image" ]; then
    cp "$BOOT_DIR/Image" "$AK3_DIR/"
else
    echo "LOI: Khong tim thay Image.gz!"
    exit 1
fi

cd "$AK3_DIR"
sed -i 's/do.devicecheck=1/do.devicecheck=0/g' anykernel.sh
sed -i 's|BLOCK=/dev/block/platform/omap/omap_hsmmc.0/by-name/boot;|BLOCK=/dev/block/bootdevice/by-name/boot;|g' anykernel.sh

ZIP_NAME="SukiSU-SUSFS-Phoenix-MIUI12.5-KSUActive-$(date +%Y%m%d-%H%M).zip"
zip -r9 "$WORKDIR/$ZIP_NAME" * -x .git README.md *placeholder
echo ">>> HOAN TAT! File flash nam tai: $WORKDIR/$ZIP_NAME"
