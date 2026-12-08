#!/bin/zsh
# Turns the green clips into small transparent ones for the app. Usage: proc.sh <clips folder> <output folder>
C=$1; O=$2; mkdir -p $O
conv() { # name source startframe endframe extra(mask|none) reversed-name
  local K=$(ffmpeg -loglevel error -i $C/$2.mp4 -vf "crop=40:40:4:4,scale=1:1" -frames:v 1 -f rawvideo -pix_fmt rgb24 - | xxd -p)
  # A darker green sits closer to black: key it more strictly, or the fur turns see-through.
  local T=0.17:0.07; [ $((16#${K:2:2})) -lt 225 ] && T=0.10:0.05
  local M=""; [ "$5" = mask ] && M=",geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='if(lt(Y,165),0,alpha(X,Y))'"
  local F="[0:v]trim=start_frame=${3}:end_frame=${4},setpts=PTS-STARTPTS,crop=720:960:0:160,chromakey=0x$K:$T,despill=green:mix=0.62:expand=0,format=rgba,split=3[a][b][c];[b]alphaextract,lutyuv=y='if(gt(val,110),255,0)',dilation,dilation,dilation,dilation,dilation,gblur=1[m];[c]drawbox=c=0xFBEAD3:t=fill,format=rgb24[p];[p][m]alphamerge[r];[r][a]overlay=format=auto,format=rgba$M,scale=360:480:flags=lanczos"
  ffmpeg -loglevel error -y -i $C/$2.mp4 -an -filter_complex "$F,format=gbrap,premultiply=inplace=1,format=bgra" -c:v hevc_videotoolbox -allow_sw 1 -alpha_quality 0.9 -q:v 50 -g 24 -tag:v hvc1 $O/$1.mov
  [ -n "$6" ] && ffmpeg -loglevel error -y -i $C/$2.mp4 -an -filter_complex "$F,reverse,format=gbrap,premultiply=inplace=1,format=bgra" -c:v hevc_videotoolbox -allow_sw 1 -alpha_quality 0.9 -q:v 50 -g 24 -tag:v hvc1 $O/$6.mov
}
for n in rest stretch shock talk dance; do conv $n $n 0 120; done
for n in scratch impatient cheer listen think needsyou; do conv $n $n 0 96; done
for n in giggle hello land walk; do conv $n $n 0 72; done
conv sleep sleep 0 96; conv work work 0 120; conv read read 0 120; conv balloon balloon 0 96; conv held held 0 72; conv hang hang 0 72 mask
conv turnout turnout 10 72; conv turnoutl turnoutl 6 72; conv stop stop 18 62; conv stopl stopl 18 62
conv sleepin sleepin 4 96 none sleepout; conv workin workin 8 72 none workout; conv readin readin 8 72 none readout; conv balloonin balloonin 8 72 none balloonout; conv hangdrop hangdrop 0 60 mask hangup
