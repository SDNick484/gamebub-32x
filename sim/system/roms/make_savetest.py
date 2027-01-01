#!/usr/bin/env python3
"""Build a minimal Genesis program (hand-assembled 68K, our own code) that uses a cartridge's save memory and
shows what it found as the screen's backdrop color:

    make_savetest.py sram|eeprom|jam|mars|marsjam <out.bin>

  blue    blank memory (0xFF): it has written the pattern 0x5A + 37k
  green   it found that pattern, and has written 0xA5 + 37k
  cyan    it found the second pattern, and has written nothing
  white   something else, or the memory didn't read back what was written

sram     256 bytes, 127 words apart, in cart SRAM at 0x200001
eeprom   16 bytes in a serial EEPROM (24C01, the product code of a Sega cart)
jam      8 bytes in a 24C02, with the wiring and the product code of the 32X NBA Jam TE, read after a repeated START
mars     like sram, with the 32X switched on: from work RAM, through the 32X's bank at 0x900000
marsjam  the same for jam
Used by sim/genesis, and it runs on hardware like any other ROM."""
import struct, sys

kind, path = sys.argv[1], sys.argv[2]
mars, jam = kind.startswith('mars'), kind.endswith('jam')
ORG = 0xFF0000 if mars else 0x200                  # mars runs in work RAM: the 32X moves the ROM away
prog = []                                          # words, or ('label', name), or (opcode, label) with a 16-bit branch
def w(*words): prog.extend(words)
def label(n): prog.append(('label', n))
def br(op, n): prog.append((op, n))
BRA, BSR, BNE, BEQ, DBRA = 0x6000, 0x6100, 0x6600, 0x6700, 0x51C8          # DBRA + register
def vdp_reg(r, v): w(0x33FC, 0x8000 | (r << 8) | v, 0x00C0, 0x0004)        # move.w #$8rvv,$C00004
def out(v):                                        # SCL in bit 1, SDA in bit 0
    if jam: w(0x14BC, v & 1, 0x157C, v >> 1, 0xFFFF)                       # move.b #sda,(a2); move.b #scl,-1(a2)
    else: w(0x14BC, v)                                                     # move.b #v,(a2)

vdp_reg(0x00, 0x04)
vdp_reg(0x01, 0x44)                                # display on, mode 5
vdp_reg(0x0C, 0x81)                                # H40
vdp_reg(0x07, 0x00)                                # backdrop = CRAM entry 0
if mars:
    w(0x33FC, 0x0001, 0x00A1, 0x5100)              # move.w #1,$A15100    32X on, SH-2s in reset
    w(0x33FC, 0x0002, 0x00A1, 0x5104)              # move.w #2,$A15104    bank 2: cart 0x200000 at 0x900000
    w(0x45F9, 0x0090, 0x0001)                      # lea    $900001,a2
else:
    w(0x45F9, 0x0020, 0x0001)                      # lea    $200001,a2

if kind == 'eeprom' or jam:
    COUNT, STEP = 8 if jam else 16, 0
    if jam: w(0x357C, 0x0000, 0xFFFF)              # move.w #0,-1(a2)      the EEPROM instead of the ROM
    # SCL is bit 1 and SDA bit 0 of the byte at a2 (jam: bit 0 at a2-1 and a2). Subroutines: start, stop, send d1, receive d4
    br(BRA, 'main')
    label('start'); out(3); out(2); out(0); w(0x4E75)
    label('stop');  out(0); out(2); out(3); w(0x4E75)
    label('send')
    w(0x7C07)                                      # moveq  #7,d6
    label('send1')
    w(0x7400, 0xD201, 0xD502)                      # moveq  #0,d2; add.b d1,d1; addx.b d2,d2    the top bit
    w(0x1482)                                      # move.b d2,(a2)
    if jam: w(0x157C, 1, 0xFFFF, 0x157C, 0, 0xFFFF)                        # move.b #1,-1(a2); move.b #0,-1(a2)
    else: w(0x0002, 0x0002, 0x1482, 0x0202, 0x0001, 0x1482)                # ori.b #2,d2; move.b d2,(a2); andi.b #1,d2; move.b d2,(a2)
    br(DBRA | 6, 'send1')
    out(1); out(3); out(1); w(0x4E75)              # the chip's acknowledge
    label('recv')
    w(0x7C07)
    label('recv1')
    out(1); out(3)
    w(0x1612, 0xE20B, 0xD904)                      # move.b (a2),d3; lsr.b #1,d3; addx.b d4,d4
    out(1)
    br(DBRA | 6, 'recv1')
    w(0x4E75)
    label('read0')                                 # start reading at address 0
    if jam:
        br(BSR, 'start'); w(0x123C, 0x00A0); br(BSR, 'send'); w(0x7200); br(BSR, 'send')
        br(BSR, 'start'); w(0x123C, 0x00A1); br(BSR, 'send')
    else:
        br(BSR, 'start'); w(0x123C, 0x0001); br(BSR, 'send')
    w(0x4E75)
    label('main')
    def read_all(check):                           # sequential read from 0; d5 = pattern
        br(BSR, 'read0')
        w(0x3E3C, COUNT - 1)                       # move.w #COUNT-1,d7
        label(check); br(BSR, 'recv')
        w(0xB805); br(BNE, 'bad')                  # cmp.b  d5,d4
        w(0x0605, 37)                              # addi.b #37,d5
        out(0); out(2); out(0)                     # acknowledge: go on
        br(DBRA | 7, check)
        br(BSR, 'stop')
    br(BSR, 'read0'); br(BSR, 'recv')
    out(1); out(3); out(1); br(BSR, 'stop')        # no acknowledge: last byte
else:
    COUNT, STEP = 256, 254
    def read_all(check):
        w(0x264A, 0x3E3C, COUNT - 1)               # movea.l a2,a3; move.w #COUNT-1,d7
        label(check)
        w(0x1813, 0xB805); br(BNE, 'bad')          # move.b (a3),d4; cmp.b d5,d4
        w(0x0605, 37, 0xD6FC, STEP)                # addi.b #37,d5; adda.w #STEP,a3
        br(DBRA | 7, check)
    w(0x1812)                                      # move.b (a2),d4

w(0x303C, 0x0E00, 0x1A3C, 0x005A)                  # move.w #blue,d0; move.b #$5A,d5
w(0x0C04, 0x00FF); br(BEQ, 'write')                # cmpi.b #$FF,d4
w(0x0C04, 0x00A5); br(BNE, 'first')                # cmpi.b #$A5,d4
w(0x303C, 0x0EE0, 0x1A3C, 0x00A5)                  # move.w #cyan,d0; move.b #$A5,d5
read_all('check3')                                 # all of 0xA5 + 37k must be there
br(BRA, 'show')
label('first')
read_all('check1')                                 # all of 0x5A + 37k must be there
w(0x303C, 0x00E0, 0x1A3C, 0x00A5)                  # move.w #green,d0; move.b #$A5,d5
label('write')
w(0x2F05)                                          # move.l d5,-(sp)
if kind == 'eeprom' or jam:
    br(BSR, 'start')
    if jam: w(0x123C, 0x00A0); br(BSR, 'send')
    w(0x7200); br(BSR, 'send')                     # address 0, write
    w(0x3E3C, COUNT - 1)
    label('write1')
    w(0x1205); br(BSR, 'send')                     # move.b d5,d1
    w(0x0605, 37)
    br(DBRA | 7, 'write1')
    br(BSR, 'stop')
else:
    w(0x264A, 0x3E3C, COUNT - 1)
    label('write1')
    w(0x1685, 0x0605, 37, 0xD6FC, STEP)            # move.b d5,(a3); addi.b #37,d5; adda.w #STEP,a3
    br(DBRA | 7, 'write1')
w(0x2A1F)                                          # move.l (sp)+,d5
read_all('check2')
br(BRA, 'show')
label('bad')
w(0x303C, 0x0EEE)                                  # move.w #white,d0
label('show')
w(0x23FC, 0xC000, 0x0000, 0x00C0, 0x0004)          # move.l #$C0000000,$C00004    CRAM entry 0
w(0x33C0, 0x00C0, 0x0000)                          # move.w d0,$C00000
label('end'); br(BRA, 'end')

labels, addr = {}, ORG
for it in prog:
    if isinstance(it, tuple) and it[0] == 'label': labels[it[1]] = addr
    else: addr += 4 if isinstance(it, tuple) else 2
code = []
for it in prog:
    if isinstance(it, int): code.append(it)
    elif it[0] != 'label': code += [it[0], (labels[it[1]] - (ORG + 2 * len(code) + 2)) & 0xFFFF]

rom = bytearray(b'\xff' * 0x800)
struct.pack_into('>II', rom, 0, 0x00FFFE00, 0x200)          # SSP, PC
rom[0x100:0x110] = b'SEGA MEGA DRIVE '
rom[0x120:0x130] = b'SAVE TEST       '
rom[0x150:0x160] = b'SAVE TEST       '
rom[0x180:0x18E] = b'GM T-8104B -00' if jam else b'GM 00001211-00' if kind == 'eeprom' else b'GM 00000000-00'
struct.pack_into('>II', rom, 0x1A0, 0, len(rom) - 1)        # ROM start/end
if kind in ('sram', 'mars'):
    rom[0x1B0:0x1B4] = b'RA\xf8\x20'
    struct.pack_into('>II', rom, 0x1B4, 0x200001, 0x20FFFF)
rom[0x1F0:0x1F3] = b'JUE'
start = 0x200
if mars:                                                    # copy the program to work RAM and go there
    boot = [0x41F9, 0x0000, 0x0240, 0x43F9, 0x00FF, 0x0000,          # lea $240,a0; lea $FF0000,a1
            0x303C, len(code) - 1, 0x32D8, 0x51C8, 0xFFFC,           # move.w #n,d0; move.w (a0)+,(a1)+; dbra d0
            0x4EF9, 0x00FF, 0x0000]                                  # jmp $FF0000
    struct.pack_into(f'>{len(boot)}H', rom, 0x200, *boot)
    start = 0x240
assert start + 2 * len(code) <= len(rom)
struct.pack_into(f'>{len(code)}H', rom, start, *code)
open(path, 'wb').write(rom)
