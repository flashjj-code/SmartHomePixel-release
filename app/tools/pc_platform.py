"""Windows source-run platform services. Secrets use the private stdin/stdout pipe."""
import base64
import datetime
import json
import pathlib
import site
import sys

site.addsitedir(str(pathlib.Path(__file__).resolve().parents[2]/".tools"))

def identity(test):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization as ser
    from cryptography.hazmat.primitives.asymmetric import ec
    name = "SmartHomePixel/m6/identity"
    if not test:
        import win32cred
        try:
            return json.loads(win32cred.CredRead(name,1)["CredentialBlob"])
        except Exception as err:
            if getattr(err,"winerror",None)!=1168:
                raise
    key = ec.generate_private_key(ec.SECP256R1())
    subject = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME,"localhost")])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(subject).issuer_name(subject)
            .public_key(key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(now-datetime.timedelta(minutes=5))
            .not_valid_after(now+datetime.timedelta(days=3650))
            .add_extension(x509.BasicConstraints(ca=True,path_length=None),critical=True)
            .add_extension(x509.SubjectAlternativeName([x509.DNSName("localhost")]),critical=False)
            .sign(key,hashes.SHA256()))
    data = dict(cert=cert.public_bytes(ser.Encoding.PEM).decode(),
                key=key.private_bytes(ser.Encoding.PEM,ser.PrivateFormat.TraditionalOpenSSL,ser.NoEncryption()).decode())
    if not test:
        win32cred.CredWrite(dict(Type=1,TargetName=name,CredentialBlob=json.dumps(data).encode(),Persist=2),0)
    return data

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
    if cmd=="qr":
        import qrcode, io
        buf = io.BytesIO()
        qrcode.make(json.dumps(req["data"],separators=(",",":")),box_size=4,border=4).save(buf,format="PNG")
        return {"png":base64.b64encode(buf.getvalue()).decode()}
    if cmd=="save":
        import win32cred
        win32cred.CredWrite(dict(Type=1,TargetName="SmartHomePixel/m6/phone/"+req["id"],
                                 CredentialBlob=req["token"].encode(),Persist=2),0)
        return {"ok":True}
    if cmd=="load":
        import win32cred
        try:
            return {"token":win32cred.CredRead("SmartHomePixel/m6/phone/"+req["id"],1)["CredentialBlob"].decode()}
        except Exception:
            return {}
    return {}

if __name__=="__main__":
    try:
        print(json.dumps(run(json.loads(sys.stdin.buffer.readline()))),flush=True)
    except Exception:
        print("{}",flush=True)
