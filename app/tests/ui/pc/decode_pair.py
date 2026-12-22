"""Decode a loopback fixture in memory over the test's private pipe."""
import base64
import io
import pathlib
import site
import sys

site.addsitedir(str(pathlib.Path(__file__).resolve().parents[4]/".tools"))
import zxingcpp
from PIL import Image

image = Image.open(io.BytesIO(base64.b64decode(sys.stdin.buffer.readline())))
result = zxingcpp.read_barcode(image)
sys.stdout.buffer.write((result.text if result else "{}").encode()+b"\n")
