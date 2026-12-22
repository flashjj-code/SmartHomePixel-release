"""Loopback client. Never print a challenge, token, PIN or payload."""
import base64, hashlib, hmac, http.client, json, pathlib, secrets, site, ssl, sys, time
site.addsitedir(str(pathlib.Path(__file__).resolve().parents[4]/".tools"))
import zxingcpp
from PIL import Image
from cryptography import x509
from cryptography.hazmat.primitives.asymmetric import ec

root = pathlib.Path(sys.argv[1])
q = json.loads(zxingcpp.read_barcode(Image.open(root/"code.png")).text)
decode = base64.b64decode
def b64(s):
    return base64.b64encode(s).decode()
def sha(s):
    return hashlib.sha256(s).digest()
der = decode(q["cert_der_b64"])
assert isinstance(x509.load_der_x509_certificate(der).public_key().curve, ec.SECP256R1)
ctx = ssl.create_default_context(cadata=ssl.DER_cert_to_PEM_cert(der))
device = "test-phone"
token = None
def request(path, obj=None):
    method = "POST" if obj is not None else "GET"
    body = obj if isinstance(obj,bytes) else (json.dumps(obj).encode() if obj is not None else b"")
    headers = {}
    if token:
        ts, n = str(int(time.time())), secrets.token_hex(16)
        msg = (method+path+ts+n+sha(body).hex()).encode()
        headers = {"X-SH-Device":device,"X-SH-Timestamp":ts,"X-SH-Nonce":n,
                   "X-SH-Sig":b64(hmac.digest(token,msg,"sha256"))}
    conn = http.client.HTTPSConnection("localhost",q["port"],context=ctx,timeout=5)
    conn.connect()
    assert conn.sock.getpeercert(True)==der
    conn.request(method,path,body,headers)
    response = conn.getresponse()
    assert response.status in (200,201), response.status
    return json.loads(response.read())
nonce = secrets.token_bytes(16)
sid = q["sid"]
challenge = decode(q["challenge"])
request("/pair/start",{"sid":sid,"client_device_id":device,"client_nonce":b64(nonce)})
pin = int.from_bytes(sha(challenge+sha(der)+nonce)[:4],"big")%1000000
key = f"{pin:06d}".encode()+challenge
proof = hmac.digest(key,device.encode()+nonce+sid.encode(),"sha256")
result = request("/pair/verify",{"sid":sid,"client_mac":b64(proof)})
token = decode(result["lan_bind_token"])
assert hmac.compare_digest(decode(result["server_mac"]),hmac.digest(key,q["pc_id"].encode()+nonce+token,"sha256"))
assert request("/homes")=={"home-a":1}
package = request("/homes/home-a/map")
for item in package["manifest"]["files"]:
    assert sha(decode(package["files"][item["path"]])).hex()==item["sha256"]
assert json.loads(decode(package["files"]["house.json"]))["map_version"]==1
data = b'{"rooms":[]}'
request("/homes/home-a/captures",{"capture_id":"mobile","manifest":{"version":1,"files":[
    {"path":"capture.json","bytes":len(data),"sha256":sha(data).hex()}]},"files":{"capture.json":b64(data)}})
wire = (root/"m5.bin").read_bytes()
step = 512*1024
for offset in range(0,len(wire),step):
    ack = request(f"/homes/home-a/captures/scan5/chunks/{offset}",wire[offset:offset+step])
    assert ack["received"] == min(offset+step,len(wire))
commit = request("/homes/home-a/captures/scan5/commit",{})
assert commit["stored"] and commit["preview"]["room_id"]=="study"
(root/"verified").touch()
