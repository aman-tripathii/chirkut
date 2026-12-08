import sys,os,time,subprocess; D=os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0,D)
from concurrent.futures import ThreadPoolExecutor
C=os.path.expanduser("~/Downloads/Chirkut/clips/")
S=" Hand-drawn 2D cartoon animation in exactly the style of the image, charming and full of personality, with weight, anticipation and follow-through like a classic animated film. The character's design, size and fur stay identical. The camera is completely locked: no zoom, no pan. The background stays the same flat solid green the whole time. No ground, no shadow, no text, no letters, no music. The whole character stays inside the frame."
R="rest"; end=" It ends in exactly the same pose as the last image."
P={
"stretch":(R,R,5,"The character feels sleepy: it gives a big yawn, stretches both arms up high, its whole body shivers with the stretch, then it relaxes."),
"scratch":(R,R,4,"The character scratches its head, puzzled, looks at its own scribble hair above, tries to blow at it, the scribble wobbles, and it shrugs."),
"impatient":(R,R,4,"The character looks straight at the viewer, points urgently at the viewer and then upward, taps one foot impatiently, hands on hips, then relaxes."),
"cheer":(R,R,4,"The character bursts with joy: crouches, jumps high twice with both fists in the air and happy closed curved eyes, lands, gives a proud salute, then relaxes."),
"shock":(R,R,5,"Something went wrong: the character freezes, its pupils shrink to tiny dots, it grabs its cheeks with both hands in horror, trembles, then slumps with a sad sigh, and slowly straightens up again."),
"giggle":(R,R,3,"The character is being tickled: it squirms and giggles with happy closed curved eyes, hugging its belly, then calms down."),
"hello":(R,R,3,"The character gives the viewer a cheerful friendly wave with one hand, tilting its head and smiling."),
"dance":(R,R,5,"The character dances happily to a steady beat of 120 beats per minute: bouncing its knees, swaying its hips, snapping fingers left and right, head bobbing, eyes closed with pleasure, scribble hair bouncing."),
"listen":(R,R,4,"The character listens attentively to the viewer: cups one hand behind the side of its head, leans forward, nods slowly twice, interested eyes."),
"think":(R,R,4,"The character thinks hard: hand on chin, eyes wandering upward left and right, head tilting, then a small nod of understanding."),
"talk":(R,R,5,"The character talks to the viewer in a lively way: its small mouth opens and closes continuously as if speaking, with friendly hand gestures and expressive eyes. It is silent in the audio."),
"stop":("side",R,3,"The walking character stops, brings its feet together, and turns its head and body directly toward the viewer by the shortest way, always showing its face, never its back."),
"sleepin":(R,"sleep",4,"The character yawns, its eyelids get heavy, it sinks down, curls up and falls asleep."),
"sleep":("sleep","sleep",4,"The character sleeps: its round body slowly rises and falls twice with deep breaths, the scribble hair drifts gently, one foot twitches."),
"workin":(R,"work",3,"The character sits down, pulls a small plain grey laptop from behind its back, opens it on its lap and starts typing."),
"work":("work","work",5,"The character types fast on the laptop, eyes scanning left and right, pauses to squint at the screen, then types again with determination."),
"readin":(R,"read",3,"The character sits down, pulls a small brown book from behind its back, opens it and starts reading."),
"read":("read","read",5,"The character reads the book: eyes move along the lines, it turns one page, raises its eyebrows surprised, and keeps reading."),
"hang":("hang","hang",3,"The character swings gently back and forth while hanging from the bar, legs kicking playfully. Hands and bar stay exactly in place."),
"hangdrop":("hang",R,3,"The character looks down, lets go of the bar, drops a short distance, lands with a soft squash of the knees, and stands up. The bar disappears at once when it lets go."),
"held":("held","held",3,"The character dangles helplessly from its scruff, swinging slightly, legs paddling in the air, eyes looking around nervously. Its position in the frame stays the same."),
"land":("held",R,3,"The falling character touches down on its feet within the first second: knees bend deep in a soft squash, arms out wobbling for balance, it shakes its head, and then stands relaxed with a calm face. It never leaves the center of the frame."),
"balloonin":(R,"balloon",3,"The character pulls a small round red balloon on a string from behind its back, the balloon rises, and gently lifts the delighted character off its feet."),
"balloon":("balloon","balloon",4,"The character floats gently while holding the balloon string, swaying slowly, legs dangling and kicking lightly, looking down and around with delight."),
"turnoutl":(R,"sidel",3,"The character decides to go somewhere: its eyes glance to the left first, then its head and body turn to the left, and it takes its first walking step to the left, ending mid-step in side view facing left."),
"stopl":("sidel",R,3,"The walking character stops, brings its feet together, and turns its head and body directly toward the viewer by the shortest way, always showing its face, never its back."),
}
def go(n):
    a,b,t,p=P[n]
    code=f"import sys; sys.path.insert(0,{D!r}); import gem; gem.video({p+end+S!r},{C+a+'_frame.png'!r},{C+b+'_frame.png'!r},{C+n+'.mp4'!r},{t})"
    for i in range(6):
        r=subprocess.run([sys.executable,"-c",code],capture_output=True,text=True); out=(r.stdout+r.stderr).strip()
        if "saved" in out: print(out,flush=True); return t
        print(n,"retry:",out[:160].replace("\n"," "),flush=True); time.sleep(20+15*i)
    return 0
if __name__=="__main__":
    with ThreadPoolExecutor(3) as ex: total=sum(ex.map(go,sys.argv[1:] or P))
    print("seconds made",total,"cost about $%.2f"%(total*0.0695))
