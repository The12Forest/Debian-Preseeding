#!/bin/bash
# Build a custom Debian ISO with preseed entries (BIOS + UEFI hybrid).
# Works with Debian 12 and 13.

if [ "$EUID" -ne 0 ]; then
    echo "Error: This script must be run as root (use sudo)." >&2
    exit 1
fi

# ---------- helpers ----------
dots() {  # dots "Text" [count]
    printf "%s" "$1"
    for _ in $(seq 1 "${2:-5}"); do sleep 0.2; printf "."; done
    echo
}

ask_yes_no() {  # ask_yes_no VARNAME "Prompt"
    local __var="$1" __answer
    while true; do
        read -p "$2 (Yes or No):   " __answer
        if [[ "$__answer" =~ ^(Yes|No)$ ]]; then
            printf -v "$__var" '%s' "$__answer"
            return
        fi
        echo "Invalid input. Please enter 'Yes' or 'No'."
    done
}

apt-get update
clear

echo "Deleting old ISO files..."
rm -f ./preseed-*.iso
if ls ./preseed-*.iso 1>/dev/null 2>&1; then
    echo "Failed to delete existing ISO files in the working dir."
    echo "Please close all programs that might have the ISO open."
    echo "If all fails, a reboot might help."
    exit 1
fi

current_dir=$(pwd)
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
clear

# ---------- questions ----------
ask_yes_no YesORNo  "Do you want to use the predefined preseed files            "
ask_yes_no YesORNoD "Do you want to download Debian (or supply the file by hand)"
ask_yes_no YesORNoU "Do you want to setup username and passwords?               "
ask_yes_no YesORNoH "Do you want to setup hostnames?                            "
ask_yes_no YesORNoB "Do you want to use the custom background?                  "

echo
if [ "$YesORNoD" == "No" ]; then
    clear
    echo "Files in your current directory:"
    echo
    ls -lh
    echo
    read -p "Enter the path to the Debian installer ISO file: " iso_path
    echo
fi

if [ "$YesORNo" == "Yes" ]; then
    isopreseedDesktopIn=preseedDesktop.cfg
    isopreseedServerIn=preseedServer.cfg
    isopreseedUndefinedIn=preseedUndefined.cfg
else
    for kind in Server Desktop Undefined; do
        clear
        echo "Files in your current directory:"
        ls
        echo
        echo "Please select the preseed file for $kind that you want to use (needs to be in the working dir.):"
        read -p "Enter name of the file: " "isopreseed${kind}In"
    done
fi

# ---------- user settings ----------
if [ "$YesORNoU" == "Yes" ]; then
    clear
    apt-get install whois -y
    clear
    read -p "Set the fullname for the main user:                                          " FULL_USER_NAME
    read -p "Set the username for the main user (all lowercase. Leave empty for default): " USER_NAME
    FIRST_NAME=$(echo "$FULL_USER_NAME" | awk '{print tolower($1)}')
    USER_NAME=${USER_NAME:-$FIRST_NAME}
    read -p "Set the password for the main user:                                         " USER_PASS
    read -p "Set the password for the root user:                                         " ROOT_PASSWORD
fi

# ---------- hostnames ----------
if [ "$YesORNoH" == "Yes" ]; then
    clear
    read -p "Hostname for the server installed with this ISO (Example 'server.local'. Empty = default):        " hostnames
    read -p "Hostname for the desktops installed with this ISO (Example 'desktop.local'. Empty = default):     " hostnamed
    read -p "Hostname for the other machines installed with this ISO (Example 'undefined.local'. Empty = default): " hostnameu
    hostnames=${hostnames:-"server.local"}
    hostnamed=${hostnamed:-"desktop.local"}
    hostnameu=${hostnameu:-"undefined.local"}
fi

# ---------- packages ----------
clear
dots "Installing required packages"
PKGS="xorriso isolinux syslinux-utils squashfs-tools"
[ "$YesORNoD" == "Yes" ] && PKGS="$PKGS curl"
[ "$YesORNoB" == "Yes" ] && PKGS="$PKGS imagemagick"
apt-get install $PKGS -y
clear

# ---------- download Debian image ----------
if [ "$YesORNoD" == "Yes" ]; then
    clear
    echo "Download Debian Image"
    echo "Mirror: debian.ethz.ch  (Switzerland)"
    echo " "
    echo "Choose a number from 1 to 7:"
    echo "1) Debian 13.8.0 (newest, maybe not working)"
    echo "2) Debian 12.11.0"
    echo "3) Debian 11.7.0"
    echo "4) Debian 10.10.0"
    echo "5) Debian 9.9.0"
    echo "6) Debian 8.8.0"
    echo "7) Supply your own url"

    while true; do
        read -p "Enter: " DBVersionCHOICE
        if [[ "$DBVersionCHOICE" =~ ^[1-7]$ ]]; then
            break
        else
            echo "Invalid input. Please enter a number between 1 and 7."
        fi
    done
    ask_yes_no YesORNoIsoDel "Do you want to delete the original iso at the end?"
    clear

    case "$DBVersionCHOICE" in
        1) version="13.8.0";  EXPECTED_HASH="3770c7a54890f7574a68a8b402e553806a81d6bccfb379554caad3a9a857931e" ;;
        2) version="12.11.0"; EXPECTED_HASH="30ca12a15cae6a1033e03ad59eb7f66a6d5a258dcf27acd115c2bd42d22640e8" ;;
        3) version="11.7.0";  EXPECTED_HASH="eb3f96fd607e4b67e80f4fc15670feb7d9db5be50f4ca8d0bf07008cb025766b" ;;
        4) version="10.10.0"; EXPECTED_HASH="c433254a7c5b5b9e6a05f9e1379a0bd6ab3323f89b56537b684b6d1bd1f8b6ad" ;;
        5) version="9.9.0";   EXPECTED_HASH="d4a22c81c76a66558fb92e690ef70a5d67c685a08216701b15746586520f6e8e" ;;
        6) version="8.8.0";   EXPECTED_HASH="2c07ff8cc766767610566297b8729740f923735e790c8e78b718fb93923b448e" ;;
    esac

    FALLBACK_URL=""
    if [ "$DBVersionCHOICE" == "7" ]; then
        read -p "Paste the full url to the file here              (Control + Shift + V):   " BASE_URL
        ask_yes_no YesORNoChecksum "Do you want to do checksum verification                  "
        if [ "$YesORNoChecksum" == "Yes" ]; then
            read -p "Paste the full SHA256SUM here:                                            " EXPECTED_HASH
        fi
        iso_path="$(basename "$BASE_URL")"
    else
        YesORNoChecksum="Yes"
        iso_name="debian-$version-amd64-netinst.iso"
        BASE_URL="https://debian.ethz.ch/debian-cd/$version/amd64/iso-cd/$iso_name"
        # Older point releases are moved to the archive
        FALLBACK_URL="https://cdimage.debian.org/cdimage/archive/$version/amd64/iso-cd/$iso_name"
        iso_path="$iso_name"
    fi

    clear
    dots "Download Debian Image"
    echo "Please wait..."
    echo

    if ! curl -fO "$BASE_URL"; then
        if [ -n "$FALLBACK_URL" ]; then
            echo "Mirror failed, trying the Debian archive..."
            if curl -fO "$FALLBACK_URL"; then
                BASE_URL="$FALLBACK_URL"
            else
                echo "Download failed from both locations."
                exit 1
            fi
        else
            echo "Download failed."
            exit 1
        fi
    fi

    clear
    if [ "$YesORNoChecksum" == "Yes" ]; then
        echo "Verifying checksum..."
        ACTUAL_HASH=$(sha256sum "$iso_path" | awk '{print $1}')
        if [ "$EXPECTED_HASH" == "$ACTUAL_HASH" ]; then
            echo "Checksum verification PASSED."
        else
            clear
            echo "Checksum verification FAILED!"
            echo "ISO:      $iso_path"
            echo "Download: $BASE_URL"
            echo "Version:  $version"
            echo "Expected: $EXPECTED_HASH"
            echo "Actual:   $ACTUAL_HASH"
            exit 1
        fi
    fi
fi

isoOut="preseed-$(basename "$iso_path")"
clear
dots "No more input needed until the ISO is built"

# ---------- extract ISO ----------
clear
dots "Creating content for ISO Image"
echo "Please wait..."
echo

umount /mnt/iso 2>/dev/null
rm -rf /mnt/iso-new
mkdir -p /mnt/iso /mnt/iso-new
mount -o loop,ro "$iso_path" /mnt/iso || { echo "Could not mount $iso_path"; exit 1; }
echo "Copying ISO content to working directory..."
cp -rT /mnt/iso/ /mnt/iso-new/
umount /mnt/iso
chmod -R u+w /mnt/iso-new   # files from the ISO are read-only

# ---------- preseed files ----------
echo "Building content for ISO Image..."
cd "$current_dir"
cp "$isopreseedDesktopIn"   /mnt/iso-new/preseeddesktop1.cfg
cp "$isopreseedServerIn"    /mnt/iso-new/preseedserver1.cfg
cp "$isopreseedUndefinedIn" /mnt/iso-new/preseedundefined1.cfg

# ---------- background image ----------
if [ "$YesORNoB" == "Yes" ]; then
    ORIG_SPLASH="/mnt/iso-new/isolinux/splash.png"
    if [ -f "$script_dir/splash.png" ]; then
        if [ -f "$ORIG_SPLASH" ] && command -v identify >/dev/null 2>&1; then
            # Match the size of the original image so the menu isn't cropped/off-centre
            DIM=$(identify -format '%wx%h' "$ORIG_SPLASH")
            echo "Original splash size: $DIM - resizing custom background to match."
            convert "$script_dir/splash.png" -resize "${DIM}^" -gravity center -extent "$DIM" /tmp/splash-resized.png
            rm -f "$ORIG_SPLASH"
            cp /tmp/splash-resized.png "$ORIG_SPLASH"
            rm -f /tmp/splash-resized.png
        else
            rm -f "$ORIG_SPLASH"
            cp "$script_dir/splash.png" "$ORIG_SPLASH"
        fi
    else
        echo "splash.png not found in $script_dir - keeping the default background."
    fi
fi

# ---------- edit preseed files ----------
edit_preseed() {  # edit_preseed FILE HOSTNAME
    local FILE="$1" HOSTNAME="$2"
    if [ "$YesORNoH" == "Yes" ]; then
        sed -i "/^#*d-i netcfg\/get_hostname string .*/d" "$FILE"
        sed -i "/^#*d-i netcfg\/get_domain string .*/d" "$FILE"
        sed -i "/^#*d-i netcfg\/hostname string .*/d" "$FILE"
        echo "d-i netcfg/hostname string $HOSTNAME" >> "$FILE"
    fi
    sed -i "s|^d-i passwd/username string .*|d-i passwd/username string $USER_NAME|" "$FILE"
    sed -i "s|^d-i passwd/user-fullname string .*|d-i passwd/user-fullname string $FULL_USER_NAME|" "$FILE"
    sed -i "/^#*d-i passwd\/root-password /d" "$FILE"
    sed -i "/^#*d-i passwd\/root-password-again /d" "$FILE"
    sed -i "/^#*d-i passwd\/root-password-crypted /d" "$FILE"
    sed -i "/^#*d-i passwd\/user-password /d" "$FILE"
    sed -i "/^#*d-i passwd\/user-password-again /d" "$FILE"
    sed -i "/^#*d-i passwd\/user-password-crypted /d" "$FILE"
    sed -i '/usermod -aG sudo [^ ]\+/d' "$FILE"
    echo "d-i passwd/root-password-crypted password $ENCRYPTED_ROOT_PASS" >> "$FILE"
    echo "d-i passwd/user-password-crypted password $ENCRYPTED_USER_PASS" >> "$FILE"
    echo "d-i preseed/late_command string in-target usermod -aG sudo $USER_NAME" >> "$FILE"
}

if [ "$YesORNoU" == "Yes" ]; then
    cd /mnt/iso-new
    ENCRYPTED_USER_PASS=$(echo -n "$USER_PASS" | mkpasswd -m sha-512 -s)
    ENCRYPTED_ROOT_PASS=$(echo -n "$ROOT_PASSWORD" | mkpasswd -m sha-512 -s)
    edit_preseed preseedserver1.cfg    "$hostnames"
    edit_preseed preseeddesktop1.cfg   "$hostnamed"
    edit_preseed preseedundefined1.cfg "$hostnameu"
fi

# ---------- BIOS (isolinux) menu entries ----------
# No vga=788: newer kernels/installers handle the framebuffer themselves.
TXT_CFG="/mnt/iso-new/isolinux/txt.cfg"
if [ -f "$TXT_CFG" ]; then
    tee -a "$TXT_CFG" > /dev/null <<EOF

label auto-wipe-server
        menu label ^Automatic Server install
        kernel /install.amd/vmlinuz
        append auto=true priority=critical file=/cdrom/preseedserver1.cfg initrd=/install.amd/initrd.gz --- quiet

label auto-wipe-desktop
        menu label ^Automatic Desktop install
        kernel /install.amd/vmlinuz
        append auto=true priority=critical file=/cdrom/preseeddesktop1.cfg initrd=/install.amd/initrd.gz --- quiet

label auto-wipe-undefined
        menu label ^Automatic Undefined install
        kernel /install.amd/vmlinuz
        append auto=true priority=critical file=/cdrom/preseedundefined1.cfg initrd=/install.amd/initrd.gz --- quiet

EOF
else
    echo "isolinux/txt.cfg not found - BIOS menu entries not added."
fi

# ---------- UEFI (GRUB) menu entries ----------
# Entries are put at the TOP of grub.cfg so they are not lost inside
# submenus or after conditional blocks (layout differs between Debian 12 and 13).
GRUB_CFG="/mnt/iso-new/boot/grub/grub.cfg"
if [ -f "$GRUB_CFG" ]; then
    cat > /tmp/grub-entries.cfg <<EOF
menuentry "Automatic Server Install" {
    set gfxpayload=keep
    linux /install.amd/vmlinuz auto=true priority=critical file=/cdrom/preseedserver1.cfg --- quiet
    initrd /install.amd/initrd.gz
}

menuentry "Automatic Desktop Install" {
    set gfxpayload=keep
    linux /install.amd/vmlinuz auto=true priority=critical file=/cdrom/preseeddesktop1.cfg --- quiet
    initrd /install.amd/initrd.gz
}

menuentry "Automatic Undefined Install" {
    set gfxpayload=keep
    linux /install.amd/vmlinuz auto=true priority=critical file=/cdrom/preseedundefined1.cfg --- quiet
    initrd /install.amd/initrd.gz
}

EOF
    cat /tmp/grub-entries.cfg "$GRUB_CFG" > /tmp/grub-new.cfg
    cp /tmp/grub-new.cfg "$GRUB_CFG"
    rm -f /tmp/grub-entries.cfg /tmp/grub-new.cfg
else
    echo "grub.cfg not found - the GRUB (UEFI) entries could not be added to the ISO."
    echo "Sleeping 10 seconds..."
    sleep 10
fi

# ---------- build the ISO ----------
clear
dots "Creating ISO Image"

cd "$current_dir"

MBR_BIN=""
for p in /usr/lib/ISOLINUX/isohdpfx.bin /usr/lib/syslinux/mbr/isohdpfx.bin; do
    [ -f "$p" ] && MBR_BIN="$p" && break
done

XORRISO_ARGS=(-as mkisofs -r -J -V "DEBIAN_PRESEED" -o "$isoOut")
[ -n "$MBR_BIN" ] && XORRISO_ARGS+=(-isohybrid-mbr "$MBR_BIN")
XORRISO_ARGS+=(-b isolinux/isolinux.bin -c isolinux/boot.cat
               -no-emul-boot -boot-load-size 4 -boot-info-table)
if [ -f /mnt/iso-new/boot/grub/efi.img ]; then
    XORRISO_ARGS+=(-eltorito-alt-boot -e boot/grub/efi.img -no-emul-boot -isohybrid-gpt-basdat)
else
    echo "Warning: boot/grub/efi.img not found - the ISO will boot in BIOS mode only."
fi

xorriso "${XORRISO_ARGS[@]}" /mnt/iso-new || { echo "ISO creation failed."; exit 1; }

# ---------- cleanup ----------
echo "Cleaning up Working Directory..."
rm -rf /mnt/iso /mnt/iso-new ./.temp

clear
printf "Preparing end Screen"
MD5="MD5:\t\t\t\t$(md5sum "$isoOut" | cut -d' ' -f1)\n"
printf "."
SHA1="SHA1:\t\t\t\t$(sha1sum "$isoOut" | cut -d' ' -f1)\n"
printf "."
SHA256="SHA256:\t\t\t\t$(sha256sum "$isoOut" | cut -d' ' -f1)\n"
printf "."
SHA512="SHA512:\t\t\t\t$(sha512sum "$isoOut" | cut -d' ' -f1)\n"
printf "."
sleep 0.9

# ---------- end screen ----------
clear
echo "Custom Debian ISO created:"
echo
printf "Script directory: \t\t%s\n" "$script_dir"
printf "ISO:              \t\t%s\n" "$iso_path"
printf "Preseed Desktop:  \t\t%s\n" "$isopreseedDesktopIn"
printf "Preseed Server:   \t\t%s\n" "$isopreseedServerIn"
printf "Preseed Undefined:\t\t%s\n" "$isopreseedUndefinedIn"
printf "Path:             \t\t%s\n" "$current_dir"
printf "Full Path:        \t\t%s/%s\n" "$current_dir" "$isoOut"
printf "Default Size:     \t\t%s\n" "$(du -h "$iso_path" | cut -f1)"
printf "Preseed Size:     \t\t%s\n" "$(du -h "$isoOut" | cut -f1)"
printf "Permissions:      \t\t%s\n" "$(stat -c %a "$isoOut")"
printf "Owner:            \t\t%s\n" "$(stat -c %U "$isoOut")"
printf "Group:            \t\t%s\n" "$(stat -c %G "$isoOut")"
echo
echo "Original Debian ISO Information:"
printf "Version:          \t\t%s\n" "$version"
printf "SHA256:           \t\t%s\n" "$EXPECTED_HASH"
printf "Download url:     \t\t%s\n" "$BASE_URL"
echo
echo "Hashes of the ISO:"
printf "$MD5"
printf "$SHA1"
printf "$SHA256"
printf "$SHA512"
echo
if [ "$YesORNoH" == "Yes" ]; then
    echo "Hostname Server:              $hostnames"
    echo "Hostname Desktop:             $hostnamed"
    echo "Hostname Undefined:           $hostnameu"
    echo
fi
if [ "$YesORNoU" == "Yes" ]; then
    echo "User Information:"
    echo "  Root:"
    echo "      Username:               root"
    echo "      Password:               $ROOT_PASSWORD"
    echo "      Encrypted:              $ENCRYPTED_ROOT_PASS"
    echo "  User:"
    echo "      Username:               $USER_NAME"
    echo "      Password:               $USER_PASS"
    echo "      Encrypted:              $ENCRYPTED_USER_PASS"
    echo
fi
# ---------- write to USB stick ----------
write_to_usb() {
    local iso_file="$current_dir/$isoOut"
    local iso_size
    iso_size=$(stat -c %s "$iso_file")

    # Work out which disk holds the system and the working directory (never offer those)
    local root_src work_src root_disk work_disk
    root_src=$(findmnt -no SOURCE / 2>/dev/null)
    work_src=$(findmnt -no SOURCE -T "$current_dir" 2>/dev/null)
    root_disk=$(lsblk -no PKNAME "$root_src" 2>/dev/null | head -n1)
    work_disk=$(lsblk -no PKNAME "$work_src" 2>/dev/null | head -n1)

    while true; do
        echo
        echo "Removable / USB disks found:"
        echo
        local devs=() name tran rm type
        while read -r name tran rm type; do
            [ "$type" != "disk" ] && continue
            [ "$tran" != "usb" ] && [ "$rm" != "1" ] && continue
            [ "$(basename "$name")" == "$root_disk" ] && continue
            [ "$(basename "$name")" == "$work_disk" ] && continue
            devs+=("$name")
            printf "  %s  %s  %s\n" "$name" \
                "$(lsblk -dno SIZE "$name")" "$(lsblk -dno MODEL "$name" | xargs)"
        done < <(lsblk -dpnr -o NAME,TRAN,RM,TYPE)

        if [ "${#devs[@]}" -eq 0 ]; then
            echo "  (none found)"
            echo
            read -p "Plug in a USB stick and press Enter to rescan, or type 'q' to skip: " ans
            [ "$ans" == "q" ] && return
            continue
        fi

        echo
        read -p "Enter the device to write to (e.g. ${devs[0]}), or 'q' to skip: " USB_DEV
        [ "$USB_DEV" == "q" ] && return

        local valid=0 d
        for d in "${devs[@]}"; do [ "$d" == "$USB_DEV" ] && valid=1; done
        if [ "$valid" -ne 1 ]; then
            echo "'$USB_DEV' is not in the list above."
            continue
        fi

        local dev_size
        dev_size=$(blockdev --getsize64 "$USB_DEV")
        if [ "$dev_size" -lt "$iso_size" ]; then
            echo "The stick is smaller than the ISO. Choose another device."
            continue
        fi

        echo
        echo "WARNING: ALL DATA on $USB_DEV will be destroyed!"
        lsblk "$USB_DEV"
        echo
        read -p "Type the device path again ($USB_DEV) to confirm: " confirm
        if [ "$confirm" != "$USB_DEV" ]; then
            echo "Confirmation did not match. Aborted."
            continue
        fi

        # Unmount everything on that device
        for p in $(lsblk -lnpo NAME "$USB_DEV" | tail -n +2); do
            umount "$p" 2>/dev/null
        done

        echo
        echo "Writing $isoOut to $USB_DEV ..."
        if dd if="$iso_file" of="$USB_DEV" bs=4M status=progress conv=fsync oflag=direct; then
            sync
            echo
            echo "Verifying..."
            if cmp -n "$iso_size" "$iso_file" "$USB_DEV"; then
                echo "Verification PASSED. You can remove the stick now."
            else
                echo "Verification FAILED - try again or use another stick."
            fi
        else
            echo "Writing failed."
        fi

        echo
        ask_yes_no YesORNoAgain "Write to another USB stick?"
        [ "$YesORNoAgain" == "No" ] && return
    done
}

echo
ask_yes_no YesORNoUSB "Do you want to write the ISO to a USB stick now?"
if [ "$YesORNoUSB" == "Yes" ]; then
    write_to_usb
fi

echo
echo "Done! Thank you for using this script. Have a nice day!"

if [ "$YesORNoIsoDel" == "Yes" ]; then
    rm -f "$iso_path"
fi