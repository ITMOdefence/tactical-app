"""Generate the native 1280x800 coordinate-chart background as PPM P6.

The square grid is a schematic. World bounds and projection belong to client.al;
there is no geographical raster or invented map calibration in this asset.
"""
from pathlib import Path
import argparse

WIDTH, HEIGHT = 1280, 800
FONT = {
'A': [14,17,17,31,17,17,17], 'B': [30,17,17,30,17,17,30],
'C': [14,17,16,16,16,17,14], 'D': [30,17,17,17,17,17,30],
'E': [31,16,16,30,16,16,31], 'F': [31,16,16,30,16,16,16],
'G': [14,17,16,23,17,17,15], 'H': [17,17,17,31,17,17,17],
'I': [14,4,4,4,4,4,14], 'J': [7,2,2,2,18,18,12],
'K': [17,18,20,24,20,18,17], 'L': [16,16,16,16,16,16,31],
'M': [17,27,21,21,17,17,17], 'N': [17,25,21,19,17,17,17],
'O': [14,17,17,17,17,17,14], 'P': [30,17,17,30,16,16,16],
'Q': [14,17,17,17,21,18,13], 'R': [30,17,17,30,20,18,17],
'S': [15,16,16,14,1,1,30], 'T': [31,4,4,4,4,4,4],
'U': [17,17,17,17,17,17,14], 'V': [17,17,17,17,17,10,4],
'W': [17,17,17,21,21,21,10], 'X': [17,17,10,4,10,17,17],
'Y': [17,17,10,4,4,4,4], 'Z': [31,1,2,4,8,16,31],
'/': [1,1,2,4,8,16,16], '+': [0,4,4,31,4,4,0],
}


def generate(path):
    pixels = bytearray(bytes((243,246,251)) * (WIDTH * HEIGHT))

    def rect(x, y, w, h, color):
        assert 0 <= x <= x+w <= WIDTH and 0 <= y <= y+h <= HEIGHT
        row = bytes(color) * w
        for yy in range(y, y+h):
            at = (yy*WIDTH+x)*3
            pixels[at:at+len(row)] = row

    def text(x, y, value, color=(40,66,88), scale=2):
        for ch in value:
            if ch != ' ':
                for yy, bits in enumerate(FONT[ch]):
                    for xx in range(5):
                        if bits & (16 >> xx):
                            rect(x+xx*scale,y+yy*scale,scale,scale,color)
            x += 6*scale

    rect(480,16,784,768,(255,255,255))
    rect(480,16,784,4,(45,92,145))
    text(496,34,'LOCAL COORDINATES')
    text(496,64,'SCHEMATIC / NO GEOREFERENCE',scale=2)
    text(496,94,'ASPECT RATIO PRESERVED',color=(101,121,140))
    rect(498,125,13,3,(224,40,54)); rect(503,120,3,13,(224,40,54))
    text(524,120,'SAVED SERVER POINT',color=(101,121,140))
    text(584,150,'Y +'); text(1176,738,'X +')
    for i in range(9):
        color = (207,219,232) if i % 2 == 0 else (232,239,247)
        rect(584+i*72,176,1,577,color)
        rect(584,176+i*72,577,1,color)
    for x,y,w,h in [(584,176,577,2),(584,751,577,2),(584,176,2,577),(1159,176,2,577)]:
        rect(x,y,w,h,(116,142,171))
    text(496,766,'USE ZOOM TO FIT SAVED POINTS',scale=1)
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_bytes(f'P6\n{WIDTH} {HEIGHT}\n255\n'.encode()+pixels)
    return path


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',type=Path,default=Path(__file__).parent.parent/'build/assets/tactical-grid.ppm')
    print(generate(parser.parse_args().output))
