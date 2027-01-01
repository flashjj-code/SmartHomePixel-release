"""Windows source-run platform services. Secrets use the private stdin/stdout pipe."""
import base64
import datetime
import json
import sys

from pc_runtime import activate

ROOT = "SmartHomePixel/"


def read(vault, name, encoding=None):
    blob = vault.CredRead(ROOT + name, 1)["CredentialBlob"]
    if isinstance(blob, str):
        return blob
    # PyWin32 writes Unicode as UTF-16LE. Older byte-valued records used UTF-8.
    if encoding is None:
        encoding = "utf-16-le" if b"\0" in blob else "utf-8"
    return blob.decode(encoding)


def write(vault, name, value):
    vault.CredWrite(dict(Type=1, TargetName=ROOT + name,
                         CredentialBlob=str(value), Persist=2), 0)


def identity(test):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization as ser
    from cryptography.hazmat.primitives.asymmetric import ec
    name = "m6/identity"
    if not test:
        import win32cred
        try:
            return json.loads(read(win32cred, name))
        except Exception as err:
            if getattr(err,"winerror",None)!=1168:
                raise
    import secrets, socket, ipaddress
    host = "sh-"+secrets.token_hex(8)+".local"
    aliases = [x509.DNSName("localhost"),x509.DNSName(host)]
    for ip in socket.gethostbyname_ex(socket.gethostname())[2]:
        addr = ipaddress.ip_address(ip)
        if addr.is_private and not addr.is_loopback:
            aliases.append(x509.IPAddress(addr))
    key = ec.generate_private_key(ec.SECP256R1())
    subject = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME,"localhost")])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(subject).issuer_name(subject)
            .public_key(key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(now-datetime.timedelta(minutes=5))
            .not_valid_after(now+datetime.timedelta(days=3650))
            .add_extension(x509.BasicConstraints(ca=True,path_length=None),critical=True)
            .add_extension(x509.SubjectAlternativeName(aliases),critical=False)
            .sign(key,hashes.SHA256()))
    data = dict(host=host,cert=cert.public_bytes(ser.Encoding.PEM).decode(),
                key=key.private_bytes(ser.Encoding.PEM,ser.PrivateFormat.TraditionalOpenSSL,ser.NoEncryption()).decode())
    if not test:
        write(win32cred, name, json.dumps(data))
    return data

def mijia_session(vault, session=None, *, logout=False):
    # Publish the field list last so a failed write cannot mix two accounts.
    root = "m7/mijia/"
    fields = ("userId", "cUserId", "deviceId", "pass_o", "ua", "passToken",
              "ssecurity", "serviceToken", "expireTime")

    if logout:
        # Remove the pointer first, including when a previous save was interrupted.
        names = ["current"] + [slot + "/" + key for slot in "ab" for key in fields]
        failed = False
        for name in names:
            try:
                vault.CredDelete(ROOT + root + name, 1)
            except Exception as error:
                if getattr(error, "winerror", None) != 1168:
                    failed = True
        return {"ok": not failed}

    try:
        current = json.loads(read(vault, root + "current"))
        if (not isinstance(current, dict) or current.get("slot") not in ("a", "b")
                or not isinstance(current.get("fields"), list)
                or current.get("encoding") not in (None, "utf-16-le", "utf-8")):
            raise ValueError("invalid session metadata")
    except Exception as error:
        if getattr(error, "winerror", None) != 1168:
            raise
        current = {}
    if session is None:
        if not current:
            return {}
        return {key: read(vault, root + current["slot"] + "/" + key, current.get("encoding"))
                for key in fields if key in current["fields"]}
    slot = "b" if current.get("slot")=="a" else "a"
    keys = [key for key in fields if session.get(key)]
    for key in keys:
        write(vault, root + slot + "/" + key, session[key])
    write(vault, root + "current", json.dumps(dict(slot=slot, fields=keys, encoding="utf-16-le")))
    for key in fields:
        if key in current.get("fields", []):
            try:
                vault.CredDelete(ROOT+root+current["slot"]+"/"+key, 1)
            except Exception as error:
                if getattr(error, "winerror", None) != 1168:
                    raise
    return {"ok": True}


def run(req):
    cmd = req["cmd"]
    if cmd=="gpu":
        import winreg
        root = r"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"
        for index in range(32):
            try:
                with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE,root+f"\\{index:04d}") as key:
                    model = winreg.QueryValueEx(key,"DriverDesc")[0]
                    if model.lower() not in req["model"].lower(): continue
                    size = winreg.QueryValueEx(key,"HardwareInformation.qwMemorySize")[0]
                    return {"mb":int(size)//1048576}
            except OSError:
                pass
        return {"mb":0}
    if cmd=="identity":
        return identity(req["test"])
    if cmd in ("mi_load", "mi_save", "mi_logout"):
        import win32cred
        return mijia_session(win32cred, req["session"] if cmd=="mi_save" else None, logout=cmd=="mi_logout")
    if cmd in ("qr", "login_qr"):
        import qrcode, io
        buf = io.BytesIO()
        payload = req["data"] if cmd=="login_qr" else json.dumps(req["data"],ensure_ascii=False,separators=(",",":"))
        qr = qrcode.QRCode(box_size=4,border=4,error_correction=qrcode.constants.ERROR_CORRECT_L)
        qr.add_data(payload)
        qr.make_image().save(buf,format="PNG")
        return {"png":base64.b64encode(buf.getvalue()).decode()}
    if cmd=="save":
        import win32cred
        write(win32cred, "m6/phone/" + req["id"], req["token"])
        return {"ok":True}
    if cmd=="load":
        import win32cred
        try:
            return {"token": read(win32cred, "m6/phone/" + req["id"])}
        except Exception as error:
            if getattr(error, "winerror", None) != 1168:
                raise
            return {}
    return {}

if __name__=="__main__":
    try:
        req = json.loads(sys.stdin.buffer.readline())
        if req["cmd"] != "gpu":
            activate()
        print(json.dumps(run(req)),flush=True)
    except Exception as exc:
        # Never forward exception text, credential blobs or request contents.
        if isinstance(exc, ImportError):
            reason = "dependency"
        elif isinstance(exc, (ValueError, UnicodeError)):
            reason = "invalid"
        else:
            reason = "credential"
        print(json.dumps({"error": reason}), flush=True)
