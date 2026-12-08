import sys,os; sys.path.insert(0,os.path.dirname(__file__)); import gem
C=os.path.expanduser("~/Downloads/Chirkut/clips/")
S=" Hand-drawn 2D cartoon animation in exactly the style of the image, charming and full of personality, with weight, anticipation and follow-through like a classic animated film. The character's design, size and fur stay identical. The camera is completely locked: no zoom, no pan. The background stays the same flat solid green the whole time. No ground, no shadow, no text, no other objects, no music. The whole character stays inside the frame."
P={"rest":("rest","The character stands and simply lives: it breathes softly, blinks, its big eyes glance curiously to the left, then up to the right, it tilts its head, its scribble hair sways and settles, and it returns to exactly the starting pose. Feet stay planted.",5),
"needsyou":("rest","The character suddenly notices the viewer, its eyes go wide, it crouches and pops up in a little jump, then waves both arms urgently over its head to get attention, bouncing on its toes, scribble hair wobbling, then calms down and returns to exactly the starting pose.",4),
"walk":("side","The character walks in place, seen from the side facing right, like on an invisible treadmill, staying in the center of the frame. Clear alternating steps at a steady brisk rhythm, legs lifting and planting, arms swinging, head bobbing, scribble hair bouncing behind the motion. A continuous walk cycle that ends in exactly the starting pose.",3)}
T={"turnout":("rest","side","The character decides to go somewhere: its eyes glance to the right first, then its head and body turn to the right, and it takes its first walking step, ending mid-step in side view exactly like the last image."),"turnin":("side","rest","The walking character takes a last step, brings its feet together, and turns its head and body toward the viewer, hair swinging and settling, ending standing relaxed exactly like the last image.")}
n=sys.argv[1]
if n in T:
    a,b,p=T[n]; gem.video(p+S,C+a+"_frame.png",C+b+"_frame.png",C+n+".mp4",3); sys.exit()
f,p,t=P[n]; gem.video(p+S,C+f+"_frame.png",C+f+"_frame.png",C+n+".mp4",t)
