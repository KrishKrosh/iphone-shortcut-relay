#!/usr/bin/env python3
"""Prints what is inside a shortcut, to see how iOS writes an action you want to use in build.py.

    python3 read.py "My shortcut.shortcut"

Make the shortcut in the Shortcuts app, then share it as a file. Needs a Mac.
"""
import base64
import os
import plistlib
import pprint
import struct
import subprocess
import sys
import tempfile

P256 = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d030107034200")  # what a P-256 public key starts with


def public_key(signed_by):
    """Files shared with anyone carry Apple's certificate. Files for people who know you carry a bare key."""
    if "SigningCertificateChain" in signed_by:
        cert = signed_by["SigningCertificateChain"][0]
        return subprocess.run(["openssl", "x509", "-inform", "der", "-noout", "-pubkey"], input=cert, capture_output=True, check=True).stdout
    der = P256 + signed_by["SigningPublicKey"][-65:]
    return b"-----BEGIN PUBLIC KEY-----\n" + base64.encodebytes(der) + b"-----END PUBLIC KEY-----\n"


def read(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"AEA1":
        return plistlib.loads(data)  # not signed
    size = struct.unpack("<I", data[8:12])[0]
    with tempfile.TemporaryDirectory() as tmp:
        key, archive = os.path.join(tmp, "key.pem"), os.path.join(tmp, "archive")
        with open(key, "wb") as f:
            f.write(public_key(plistlib.loads(data[12:12 + size])))
        subprocess.run(["aea", "decrypt", "-i", path, "-o", archive, "-sign-pub", key], check=True)
        subprocess.run(["aa", "extract", "-i", archive, "-d", tmp], check=True)
        with open(os.path.join(tmp, "Shortcut.wflow"), "rb") as f:
            return plistlib.load(f)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    w = read(sys.argv[1])
    pprint.pprint({k: w[k] for k in ("WFWorkflowTriggers", "WFWorkflowActions") if k in w}, width=140, sort_dicts=False)
