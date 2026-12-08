import sys,os; sys.path.insert(0,'.'); import gem
from concurrent.futures import ThreadPoolExecutor
C=os.path.expanduser("~/Downloads/Chirkut/clips/")
B=" Draw exactly the same character as in the image: identical black scruffy fur, proportions, big uneven cream eyes, scribble coil of hair, thin limbs, pencil texture. Keep it at exactly the same size in the frame as in the image. Plain flat solid pure green background (#00FF00). No ground, no shadow, no text, no letters, no motion lines, no extra marks."
K={"sleep":"New pose: curled up on its side-front asleep on the floor, body resting where its feet are in the image, eyes closed as two soft curved lines, peaceful.",
"work":"New pose: sitting on the floor cross-legged where its feet are in the image, facing the viewer slightly right, typing with both hands on a small plain grey laptop that rests on its lap, laptop seen from behind with a completely blank lid and no logo, eyes looking down at the screen, concentrated.",
"read":"New pose: sitting on the floor cross-legged where its feet are in the image, reading a small open brown book held in both hands, eyes looking down at the pages, absorbed.",
"hang":"New pose: hanging by both hands from an invisible horizontal bar above its head: both thin arms stretched straight up past the sides of its head, hands gripping, body and legs dangling straight down, eyes looking at the viewer, playful. The hands must be higher than the scribble hair.",
"held":"New pose: dangling in the air as if picked up by the scruff of its neck by an invisible hand: shoulders up, arms and legs hanging loose and slightly spread, eyes wide and surprised looking up.",
"balloon":"New pose: floating in the air holding the string of one small round red balloon with its right hand raised, the balloon above and beside its head fully inside the frame, legs dangling, delighted face. Draw the character slightly smaller if needed so that everything fits."}
def go(n):
    gem.image("gemini-3-pro-image",K[n]+B,[C+"rest_frame.png"],C+n+"_key.png")
    os.system(f"ffmpeg -loglevel error -y -i '{C}{n}_key.png' -vf 'scale=720:1280:force_original_aspect_ratio=increase,crop=720:1280' -update 1 '{C}{n}_frame.png'")
with ThreadPoolExecutor(3) as p: list(p.map(go,sys.argv[1:] or K))
