import socket
import struct

def frame(flags, sequence=0, body=b"", ack=0):
    return struct.pack(">6H", flags << 11 | (12 + len(body)), 0x8071,
                       ack, 0, 0, sequence) + body

def command(tag, data):
    return struct.pack(">HH4s", 8 + len(data), 0, tag.encode()) + data

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.bind(("127.0.0.1", 9910))
sock.settimeout(15)
hello, client = sock.recvfrom(2048)
assert len(hello) == 20 and hello[:2] == bytes.fromhex("1014")
sock.sendto(frame(2), client)
sock.recvfrom(2048)
source = bytearray(36)
source[1] = 2
source[22:26] = b"CAM2"
source[35] = 1
initial = command("_pin", b"Fixture ATEM") + command("InPr", source)
ready = command("PrvI", bytes([0, 0, 0, 1])) + command("InCm", b"")
for packet in [frame(1, 2, ready), frame(1, 1, initial), frame(1, 2, ready)]:
    sock.sendto(packet, client)
while True:
    packet, client = sock.recvfrom(2048)
    if packet[16:20] == b"CPvI":
        assert packet[20:] == bytes([0, 0, 0, 2])
        sock.sendto(frame(16, ack=int.from_bytes(packet[10:12], "big")), client)
        sock.sendto(frame(1, 3, command("PrvI", packet[20:])), client)
        break
