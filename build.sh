#!/usr/bin/env bash
set -e

WORKDIR=$(pwd)
KERNEL_DIR="$WORKDIR/kernel"
CLANG_DIR="$WORKDIR/clang"
AK3_DIR="$WORKDIR/AnyKernel3"
DEFCONFIG="phoenix_defconfig"

# Khai bao URL ngay trong Linux bash de tranh loi copy
P="https"
GH="$P://github.com"
GH_RAW="$P://://githubusercontent.com"
GH_API="$P://api.github.com"
GL="$P://gitlab.com"

echo ">>> 1. Dang tai source kernel phoenix-r-oss..."
git clone --depth=1 -b phoenix-r-oss "$GH/MiCode/Xiaomi_Kernel_OpenSource.git" "$KERNEL_DIR"

echo ">>> 2. Dang lay link va tai Toolchain Clang..."
mkdir -p "$CLANG_DIR"
CLANG_URL=$(curl -s "$GH_API/repos/ZyCromerZ/Clang/releases/latest" | grep "browser_download_url" | grep "tar.gz" | head -n 1 | cut -d '"' -f 4)
echo "Link Clang: $CLANG_URL"
wget -q "$CLANG_URL" -O clang.tar.gz
tar -xzf clang.tar.gz -C "$CLANG_DIR"
rm -f clang.tar.gz

echo ">>> 3. Dang tich hop SukiSU-Nova (nhanh builtin)..."
cd "$KERNEL_DIR"
curl -LSs "$GH_RAW/SukiSU-Nova/SukiSU-Nova/builtin/kernel/setup.sh" | bash -s builtin

echo ">>> 4. Dang tai va ap dung SUSFS 4.14 + Manual Hooks..."
git clone --depth=1 -b kernel-4.14 "$GL/simonpunk/susfs4ksu.git" "$WORKDIR/susfs4ksu"
cp "$WORKDIR/susfs4ksu/kernel_patches/fs/"* "$KERNEL_DIR/fs/"
cp "$WORKDIR/susfs4ksu/kernel_patches/include/linux/"* "$KERNEL_DIR/include/linux/"
patch -p1 --fuzz=3 < "$WORKDIR/susfs4ksu/kernel_patches/50_add_susfs_in_kernel-4.14.patch" || true
patch -p1 --fuzz=3 < "$WORKDIR/patches/sukisu_susfs_4.14.patch" || true

echo ">>> 5. Dang cap nhat cau hinh defconfig..."
CONFIG_FILE="arch/arm64/configs/$DEFCONFIG"
cat <<EOF >> "$CONFIG_FILE"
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
    CC=clang \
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