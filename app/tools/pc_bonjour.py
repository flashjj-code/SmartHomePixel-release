"""Advertise committed versions until the editor closes its pipe."""
import json
import pathlib
import site
import socket
import sys
site.addsitedir(str(pathlib.Path(__file__).resolve().parents[2]/".tools"))
from zeroconf import ServiceInfo, Zeroconf

def info(event, addresses):
    if event["type"].rstrip(".") != "_smarthome._tcp":
        raise ValueError("unexpected Bonjour service type")
    service = "_smarthome._tcp"
    if not service.endswith(".local"):
        service += ".local"
    service += "."
    pc = event["txt"]["pc_id"]
    return ServiceInfo(service, pc+"."+service, addresses=addresses,
                       port=event["port"], properties=event["txt"], server=pc+".local.")

if __name__=="__main__":
    addresses = [socket.inet_aton(ip) for ip in socket.gethostbyname_ex(socket.gethostname())[2]
                 if not ip.startswith("127.")]
    with Zeroconf() as zc:
        previous = None
        for line in sys.stdin:
            current = info(json.loads(line),addresses)
            if previous is None:
                zc.register_service(current)
            else:
                zc.update_service(current)
            previous = current
        if previous is not None:
            zc.unregister_service(previous)
