#!/usr/bin/env python3
"""Makes a password per name and an API key.

    make_logins.py <folder> alice bob

Writes two new files and prints no secret:
  <folder>/openwall-logins.txt  the passwords and the key, for the people
  <folder>/openwall.env         their hashes, for the server
"""
import base64, hashlib, os, secrets, sys

folder, names = sys.argv[1], sys.argv[2:]
# No characters that look alike.
LETTERS = "abcdefghijkmnpqrstuvwxyz23456789"


def word():
    return "-".join("".join(secrets.choice(LETTERS) for _ in range(5)) for _ in range(4))


def stored(password):
    salt = secrets.token_urlsafe(16)
    raw = hashlib.pbkdf2_hmac("sha512", password.encode(), salt.encode(), 210_000, 32)
    return salt + "." + base64.urlsafe_b64encode(raw).decode().rstrip("=")


def write(name, text):
    # "x": never over an existing file.
    path = os.path.join(folder, name)
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", newline="\n") as f:
        f.write(text)
    print("wrote", path)


passwords = {n: word() for n in names}
key = "ow_" + secrets.token_urlsafe(32)
write("openwall-logins.txt", "".join(f"{n}: {p}\n" for n, p in passwords.items()) + f"API key: {key}\n")
write(
    "openwall.env",
    f"SECRET_KEY_BASE={secrets.token_urlsafe(64)}\n"
    f"OPENWALL_USERS={';'.join(f'{n}={stored(p)}' for n, p in passwords.items())}\n"
    f"OPENWALL_API_KEY_SHA256={hashlib.sha256(key.encode()).hexdigest()}\n",
)
