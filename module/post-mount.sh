#!/system/bin/sh
set -u
MODDIR=${0%/*}

# busybox is the only mount that accepts --bind reliably here (docs/DEV_NOTES.md).
BB=/data/adb/ksu/bin/busybox
[ -x "$BB" ] || BB=/data/adb/magisk/busybox
[ -x "$BB" ] || BB=

bind_library() {
    NAME=$1
    SOURCE="$MODDIR/system/odm/lib64/$NAME"
    TARGET="/odm/lib64/$NAME"
    # A backend this device does not ship is skipped, not fatal: the OnePlus 15 build has no
    # X9/X10 photo backends, and an unguarded miss aborted the whole script under set -e.
    [ -f "$SOURCE" ] || return 0
    [ -f "$TARGET" ] || return 0
    chown root:root "$SOURCE" 2>/dev/null
    chmod 0644 "$SOURCE" 2>/dev/null
    toybox chcon u:object_r:same_process_hal_file:s0 "$SOURCE" 2>/dev/null || true
    if [ -n "$BB" ]; then
        $BB mount --bind "$SOURCE" "$TARGET" 2>/dev/null || true
    else
        mount --bind "$SOURCE" "$TARGET" 2>/dev/null || true
    fi
}

# libBasicTonePhoto.so is the 8 KB router stub and is byte-identical to the stock file on this
# device, so binding it changes nothing. The X9/X10 backends do not exist here.
bind_library libBasicTonePhoto.so
# libAlgoInterface.so is deliberately NOT bound: PLK110 must keep its stock engine library.

exit 0
