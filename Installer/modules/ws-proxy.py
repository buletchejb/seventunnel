#!/usr/bin/env python3
"""SSH over WebSocket-style HTTP Upgrade. Usage: ws-proxy.py LISTEN_PORT SSH_PORT
HTTP Upgrade requests get '101', plain HTTP proxy requests (CONNECT / injected GET) get '200', then a raw byte stream;
plain SSH passes straight through.
The destination is always the local SSH server."""
import asyncio, base64, hashlib, re, sys

GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


async def pipe(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
    except OSError:
        pass
    finally:
        writer.close()


async def handshake(reader, writer):
    """Return bytes to forward to SSH, or None to drop the connection."""
    try:
        head = await asyncio.wait_for(reader.read(4096), 3)
    except asyncio.TimeoutError:
        return b""  # client waits for the SSH banner
    if not head:
        return None
    if b"SSH-".startswith(head[:4]):
        return head
    if head[0] == 0:
        return head  # raw OpenVPN over TCP (2-byte length prefix), no HTTP payload in front
    while b"\r\n\r\n" not in head:
        more = await asyncio.wait_for(reader.read(4096), 10)
        if not more or len(head) > 16384:
            return None
        head += more
    request, _, rest = head.partition(b"\r\n\r\n")
    if not re.search(rb"(?im)^upgrade:\s*websocket", request):
        # Plain HTTP proxy style (CONNECT / injected GET payload): answer 200 and tunnel to the local SSH only.
        # Anything that is not a well-formed request line is refused; the destination is never taken from the client.
        line = request.split(b"\r\n", 1)[0]
        if not re.match(rb"^[A-Z]{3,10} \S+ HTTP/1\.[01]$", line):
            writer.write(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n")
            return None
        if line.startswith(b"CONNECT "):
            writer.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
        else:
            writer.write(b"HTTP/1.1 200 OK\r\n\r\n")
        await writer.drain()
        # extra injected requests sent back to back: skip them up to the SSH banner
        while rest and b"SSH-" not in rest and re.match(rb"^[A-Z]{3,10} ", rest):
            try:
                more = await asyncio.wait_for(reader.read(4096), 2)
            except asyncio.TimeoutError:
                break
            if not more:
                return None
            rest += more
        start = rest.find(b"SSH-")
        return rest[start:] if start >= 0 else b""
    reply = b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
    key = re.search(rb"(?im)^sec-websocket-key:\s*(\S+)", request)
    if key:
        accept = base64.b64encode(hashlib.sha1(key.group(1) + GUID).digest())
        reply += b"Sec-WebSocket-Accept: " + accept + b"\r\n"
    writer.write(reply + b"\r\n")
    await writer.drain()
    start = rest.find(b"SSH-")
    return rest[start:] if start >= 0 else b""


async def handle(reader, writer, ssh_port):
    try:
        first = await handshake(reader, writer)
        if first is None:
            writer.close()
            return
        ssh_reader, ssh_writer = await asyncio.open_connection("127.0.0.1", ssh_port)
        ssh_writer.write(first)
        await asyncio.gather(pipe(reader, ssh_writer), pipe(ssh_reader, writer))
    except (OSError, asyncio.TimeoutError):
        writer.close()


async def main():
    port, ssh_port = int(sys.argv[1]), int(sys.argv[2])
    server = await asyncio.start_server(lambda r, w: handle(r, w, ssh_port), "0.0.0.0", port)
    async with server:
        await server.serve_forever()


asyncio.run(main())
