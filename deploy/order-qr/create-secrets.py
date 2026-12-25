#!/usr/bin/env python3
"""Create missing Secrets directly through stdin. Never write credentials to disk."""
import base64
import getpass
import json
import secrets
import subprocess

NAMESPACE = "order-qr"
KUBECTL = ["kubectl", "-n", NAMESPACE]


def ask(label):
    value = getpass.getpass(label + " (hidden): ").strip()
    if not value:
        raise SystemExit("Missing " + label)
    return value


def create_if_missing(name, factory, secret_type="Opaque"):
    existing = subprocess.check_output(
        KUBECTL + ["get", "secret", name, "--ignore-not-found", "-o", "name"]
    ).strip()
    if existing:
        print("Keeping existing", name)
        return
    obj = {
        "apiVersion": "v1", "kind": "Secret",
        "metadata": {"name": name, "namespace": NAMESPACE},
        "type": secret_type, "stringData": factory(),
    }
    subprocess.run(KUBECTL + ["create", "-f", "-"],
                   input=json.dumps(obj).encode(), check=True)


def registry():
    username = input("Harbor pull robot full username: ").strip()
    if not username:
        raise SystemExit("Missing username")
    password = ask("Harbor pull robot token")
    auth = base64.b64encode((username + ":" + password).encode()).decode()
    return {".dockerconfigjson": json.dumps({"auths": {
        "harbor.phanhuukhoinguyen.id.vn": {"auth": auth}
    }})}


def runtime():
    values = {key: secrets.token_hex(32) for key in (
        "DB_PASSWORD", "POSTGRES_PASSWORD", "JWT_SECRET", "QR_SIGNING_SECRET", "REDIS_PASSWORD"
    )}
    for key in ("PAYOS_CLIENT_ID", "PAYOS_API_KEY", "PAYOS_CHECKSUM_KEY",
                "CLOUDINARY_CLOUD_NAME", "CLOUDINARY_API_KEY", "CLOUDINARY_API_SECRET"):
        values[key] = ask(key)
    for key in ("MAIL_USERNAME", "MAIL_PASSWORD", "BREVO_API_KEY"):
        values[key] = getpass.getpass(key + " (optional, Enter to skip): ").strip()
    return values


if __name__ == "__main__":
    create_if_missing("harbor-pull", registry, "kubernetes.io/dockerconfigjson")
    create_if_missing("qr-runtime", runtime)
