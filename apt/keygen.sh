#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodobian authors
#
# Create the Dodotux archive key, once, by hand, in your own terminal.
#
# The key is a primary key that can only certify, plus a signing subkey that signs releases.
# The primary secret goes to the password manager and leaves this machine; only the signing
# subkey stays in the keyring, so a stolen laptop can sign until the subkey is revoked but can
# never mint a new one. Another machine that should sign releases imports subkey-secret.asc.
#
# Usage: apt/keygen.sh [output-dir]       (default: ~/dodotux-archive-key)
# Leaves in output-dir: primary-secret.asc, subkey-secret.asc, revoke.asc (all three go to the
# password manager, then delete the directory), and writes the public key to
# packages/dodotux-archive-keyring/keyrings/dodotux-archive-keyring.asc in this repository.
# gpg asks for a passphrase through pinentry; use a strong one and store it with the files.

set -eu

uid='Dodotux Archive Signing Key'
subkey_expiry=2y
repo=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$HOME/dodotux-archive-key}

if gpg --with-colons --list-keys "=$uid" >/dev/null 2>&1; then
	echo "a key \"$uid\" already exists in this keyring; refusing to make a second one" >&2
	exit 1
fi
[ ! -e "$out" ] || { echo "$out already exists; move it away first" >&2; exit 1; }
pub=$repo/packages/dodotux-archive-keyring/keyrings/dodotux-archive-keyring.asc
[ ! -e "$pub" ] || { echo "$pub already exists: the archive has a key" >&2; exit 1; }

umask 077
mkdir -p "$out"
finished=
# Stopped before anything was written (pinentry cancelled): leave no empty directory behind.
# Stopped after the key was made, by an error or by Ctrl-C: say how to start over, since a rerun
# refuses an existing key. Asked of the keyring, not of $?, which is 0 after a signal in some shells.
stopped() {
	rmdir "$out" 2>/dev/null || true
	[ -z "$finished" ] || return 0
	made=$(gpg --with-colons --list-keys "=$uid" 2>/dev/null | awk -F: '/^fpr/ { print $10; exit }')
	[ -n "$made" ] || return 0
	echo "stopped halfway; the key $made may still hold its primary secret. To start over:" >&2
	echo "  gpg --delete-secret-and-public-key $made; rm -rf $out; rm -f $pub" >&2
}
trap stopped EXIT
# dash runs no EXIT trap when killed by a signal: turn the signal into an exit.
trap 'exit 130' INT TERM HUP

gpg --quick-generate-key "$uid" ed25519 cert never
fpr=$(gpg --with-colons --list-keys "=$uid" | awk -F: '/^fpr/ { print $10; exit }')
gpg --quick-add-key "$fpr" ed25519 sign "$subkey_expiry"

gpg --armor --export-secret-keys "$fpr" >"$out/primary-secret.asc"
gpg --armor --export-secret-subkeys "$fpr" >"$out/subkey-secret.asc"
rev=${GNUPGHOME:-$HOME/.gnupg}/openpgp-revocs.d/$fpr.rev
mv "$rev" "$out/revoke.asc"
mkdir -p "$(dirname "$pub")"
gpg --armor --export "$fpr" >"$pub"

# Drop the primary secret: delete the whole secret key, then bring back only the subkey.
gpg --batch --yes --delete-secret-keys "$fpr"
gpg --import "$out/subkey-secret.asc"

primary=$(gpg --with-colons --list-secret-keys "$fpr" | awk -F: '$1 == "sec" { print $15 }')
[ "$primary" = '#' ] || { echo "the primary secret is still in the keyring; check gpg -K" >&2; exit 1; }
finished=1

echo
gpg --list-secret-keys --keyid-format long "$fpr"
echo "fingerprint: $fpr"
echo "public key:  $pub"
echo "now: put $out/*.asc and the passphrase into the password manager, then: rm -r $out"
