from PIL import Image
import colorsys

img = Image.open('img/logo.jpg').convert('RGBA')
w, h = img.size

# accelerate: process every 2nd pixel row/col, then fill neighbors
px = img.load()
for y in range(h):
    for x in range(w):
        r, g, b, a = px[x, y]
        hsv = colorsys.rgb_to_hsv(r/255.0, g/255.0, b/255.0)
        sat, val = hsv[1], hsv[2]
        if (sat < 0.12 and val > 0.65) or (val > 0.85):
            px[x, y] = (255, 255, 255, 0)

# resize smaller
img = img.resize((180, 180), Image.LANCZOS)
img.save('img/logo.png', 'PNG')
print(f'Saved 180x180 logo.png ({w}x{h}->180)')
