"""Loopback-only, single-client UDP forwarding for QEMU's multicast Ethernet link."""
import select
import socket
import struct
import threading

GROUP = "239.44.0.2"
MAC_PREFIX = bytes.fromhex("5254004454")
GATE_MAC = MAC_PREFIX + bytes([254])


def checksum(data: bytes) -> int:
    total = sum(struct.unpack(f"!{len(data) // 2}H", data))
    while total >> 16:
        total = (total & 0xffff) + (total >> 16)
    return ~total & 0xffff


def wrap(data: bytes, node: int) -> bytes:
    ip = struct.pack("!BBHHHBBH4s4s", 0x45, 0, len(data) + 28, 0, 0, 64, 17, 0,
                     bytes([10, 44, 0, 254]), bytes([10, 44, 0, node]))
    ip = ip[:10] + struct.pack("!H", checksum(ip)) + ip[12:]
    return (MAC_PREFIX + bytes([node]) + GATE_MAC + b"\x08\x00" + ip
            + struct.pack("!HHHH", 4435, 4434, len(data) + 8, 0) + data)


class Forward:
    def __init__(self, ethernet_port: int, node=1, *, listen_address="127.0.0.1", listen_port=0):
        self.ethernet_port = ethernet_port
        self.node = node
        self.listen_port = listen_port
        self.listen_address = listen_address
        self.ethernet = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.closed = threading.Event()
        self.thread = threading.Thread(target=self.run, daemon=True)

    def __enter__(self):
        self.ethernet.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.ethernet.bind(("", self.ethernet_port))
        self.ethernet.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP,
                                 socket.inet_aton(GROUP) + socket.inet_aton("127.0.0.1"))
        self.ethernet.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton("127.0.0.1"))
        self.udp.bind((self.listen_address, self.listen_port))
        self.port = self.udp.getsockname()[1]
        self.thread.start()
        return self

    def __exit__(self, *_):
        self.closed.set()
        self.thread.join()
        self.ethernet.close()
        self.udp.close()

    def run(self):
        client = None
        while not self.closed.is_set():
            readable, _, _ = select.select([self.udp, self.ethernet], [], [], 0.1)
            for source in readable:
                data, address = source.recvfrom(65535)
                if source is self.udp:
                    if len(data) > 1472:
                        continue
                    client = address
                    self.ethernet.sendto(wrap(data, self.node), (GROUP, self.ethernet_port))
                elif (client and len(data) >= 42 and data[:6] == GATE_MAC
                      and data[6:12] == MAC_PREFIX + bytes([self.node])
                      and data[34:38] == struct.pack("!HH", 4434, 4435)):
                    length = struct.unpack_from("!H", data, 38)[0]
                    if 8 <= length <= len(data) - 34:
                        self.udp.sendto(data[42:34 + length], client)
