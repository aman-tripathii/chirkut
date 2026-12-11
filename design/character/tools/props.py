"""Draws each prop and mark alone, in the owner's sketch style, on green, for parts cutting.
python3 props.py [names...]   (uses gem.py; the references are the owner's own sticker boards)"""
import sys, os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); import gem
from concurrent.futures import ThreadPoolExecutor
A = os.path.expanduser("~/Downloads/Chirkut/chirkut_assets_v1/"); OUT = os.path.expanduser("~/Downloads/Chirkut/clips/props/")
REFS = [A + "Chirkut Character Sticker Board.png", A + "Pasted 11-12-2026 at 19.21.34.png"]
STYLE = (" Draw ONLY this one object, alone, large and centred, filling about two thirds of the frame. No character, no hands, no face."
         " Same hand-drawn style as the reference images: soft pencil and ink texture, warm sepia and cream tones, slightly uneven sketchy outlines."
         " Plain flat solid pure green background (#00FF00), nothing else: no ground, no shadow, no text, no letters, no extra marks.")
INK = (" Draw ONLY this mark, alone, large and centred. Loose hand-drawn dark brown-black ink line, the same sketchy pencil style as the small marks in the reference images."
       " Plain flat solid pure green background (#00FF00), nothing else: no character, no shadow, no text.")
K = {
 "popcorn": "A classic paper popcorn bucket with wide vertical muted-red and cream stripes, heaped full of fluffy cream popcorn, seen from the front." + STYLE,
 "kernel": "One single fluffy piece of popped popcorn, cream coloured." + STYLE,
 "mug": "A plain cream ceramic coffee mug without a handle visible, seen from the front, straight sides, no logo and no symbol on it." + STYLE,
 "headphones": "A pair of large over-ear headphones in warm grey, seen exactly from the front as if worn on a wide round head that is not drawn: a wide headband arching over the top and two big round ear cups at the far left and right, with a wide empty gap between the cups." + STYLE,
 "sunglasses": "A pair of black wayfarer sunglasses seen exactly from the front, dark lenses with a soft pale highlight, temples not visible." + STYLE,
 "crown": "A small simple golden-yellow paper crown with three points, seen from the front." + STYLE,
 "pillow": "A soft plump cream-white rectangular bed pillow, slightly squashed, seen from the front." + STYLE,
 "heart": "A soft plump peach-orange heart, like a cushion." + STYLE,
 "beanbag": "A big soft cream-beige bean bag chair seen from the front, squashed in the middle as if someone sits in it." + STYLE,
 "notes": "Three small music notes floating, two eighth notes and one beamed pair." + INK,
 "question": "One bold question mark." + INK,
 "exclaim": "Three short bold surprise lines fanning out, like a comic 'surprise' mark, no dot." + INK,
 "scribble": "A messy tangled scribble ball with a short squiggly tail below it, the comic mark for being annoyed." + INK,
 "sparkle": "Two four-pointed sparkle stars, one larger and one smaller." + INK,
 "hearts": "Two small solid hearts, one larger and one smaller, slightly tilted." + INK,
 "bulb": "A light bulb with short rays around it, the comic mark for an idea." + INK,
}
def go(n):
    for attempt in range(3):                      # the connection sometimes drops mid-handshake
        try: return gem.image("gemini-3-pro-image", K[n], REFS, OUT + n + ".png", aspect="1:1")
        except Exception as e: print("retry", n, type(e).__name__)
os.makedirs(OUT, exist_ok=True)
with ThreadPoolExecutor(4) as p: list(p.map(go, sys.argv[1:] or K))
