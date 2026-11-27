import struct, os
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'probes')
os.makedirs(OUT, exist_ok=True)
CLK = 1789773

def vgm(events, path):
    # events: list of ('w', reg, data) or ('wait', samples)
    body = bytearray(); total = 0
    for e in events:
        if e[0] == 'w':
            body += bytes([0xA0, e[1], e[2]])
        else:
            n = e[1]; total += n
            while n > 0:
                if n >= 16 and n not in (735, 882):
                    w = min(n, 65535); body += bytes([0x61, w & 0xFF, w >> 8]); n -= w
                elif n == 735: body += b'\x62'; n = 0
                elif n == 882: body += b'\x63'; n = 0
                else:
                    w = min(n, 16); body += bytes([0x70 + w - 1]); n -= w
    body += b'\x66'
    hdr = bytearray(0x100)
    hdr[0:4] = b'Vgm '
    struct.pack_into('<I', hdr, 0x08, 0x171)
    struct.pack_into('<I', hdr, 0x18, total)
    struct.pack_into("<I", hdr, 0x34, 0x100 - 0x34)
    struct.pack_into('<I', hdr, 0x74, CLK)
    struct.pack_into('<I', hdr, 0x04, 0x100 + len(body) - 4)
    open(path, 'wb').write(hdr + body)

def W(reg, data): return ('w', reg, data)
def WAIT(sec): return ('wait', int(sec * 44100))

# P1: tone A 440 Hz (TP=254), vol 15
vgm([W(7, 0x3E), W(0, 254 & 0xFF), W(1, 254 >> 8), W(8, 15), WAIT(0.5)], f'{OUT}/p1_tone440.vgm')
# P2: level steps 15,11,7,3,1
ev = [W(7, 0x3E), W(0, 254 & 0xFF), W(1, 254 >> 8)]
for v in (15, 11, 7, 3, 1):
    ev += [W(8, v), WAIT(0.2)]
vgm(ev, f'{OUT}/p2_levels.vgm')
# P3: noise only, NP=8
vgm([W(7, 0x37), W(6, 8), W(8, 15), WAIT(1.0)], f'{OUT}/p3_noise.vgm')
# P4: envelope shape 8 (repeat decay), EP=0x0800
vgm([W(7, 0x3E), W(0, 254 & 0xFF), W(1, 254 >> 8), W(8, 0x10),
     W(11, 0x00), W(12, 0x08), W(13, 0x08), WAIT(1.2)], f'{OUT}/p4_env_repeat.vgm')
# P5: envelope shape 0x0D (attack, hold high), EP=0x0400
vgm([W(7, 0x3E), W(0, 254 & 0xFF), W(1, 254 >> 8), W(8, 0x10),
     W(11, 0x00), W(12, 0x04), W(13, 0x0D), WAIT(0.6)], f'{OUT}/p5_env_attack_hold.vgm')
print('probes written to', OUT)
