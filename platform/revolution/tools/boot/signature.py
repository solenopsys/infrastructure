"""Optional Ed25519 release policy. Node-local boot results never enter the signature."""
from pathlib import Path

from .store import check_hash, require


def message(version):
    return b"Revolution/RVSTART2\0" + bytes.fromhex(check_hash(version))


def sign(version, path):
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

    key = serialization.load_pem_private_key(Path(path).read_bytes(), password=None)
    require(isinstance(key, Ed25519PrivateKey), "expected Ed25519 signing key")
    return key.sign(message(version))


def publisher(path):
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

    key = serialization.load_pem_public_key(Path(path).read_bytes())
    require(isinstance(key, Ed25519PublicKey), "expected Ed25519 publisher")
    return key.public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw).hex()


def verify(version, public_key, signature):
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

    try:
        Ed25519PublicKey.from_public_bytes(bytes.fromhex(public_key)).verify(signature, message(version))
    except InvalidSignature as error:
        raise ValueError("invalid release signature") from error
