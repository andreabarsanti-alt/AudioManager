#!/bin/bash
# Test material in <folder>: Gig/ (short files) and Concerts/ (songs, applause, speech) with the true times in truth.json.
set -e
mkdir -p "$1/parts" "$1/Concerts" "$1/Gig"; cd "$1/Gig"
g() { ffmpeg -v error -y -nostdin -f lavfi -i "sine=frequency=$1:duration=6" "${@:2}"; }
g 220 -metadata title="First Song" -metadata artist="Test Band" -metadata album="Demo" 01.mp3 & g 330 -metadata title="Second Song" 02.m4a &
g 440 03.wav & g 550 -metadata title="Fourth" 04.flac & g 660 05.aiff & wait
echo "not audio" > 06-broken.mp3
cd ../parts
F="ffmpeg -v error -y -nostdin"; A="-ar 44100 -ac 2 -c:a pcm_s16le"
song() {
$F -f lavfi -i "aevalsrc='0.16*(sin(2*PI*t*$3*(1+0.335*gt(mod(t,8),4)))+0.7*sin(2*PI*t*$3*1.26*(1+0.335*gt(mod(t,8),4)))+0.6*sin(2*PI*t*$3*1.5*(1+0.335*gt(mod(t,8),4)))+0.4*sin(2*PI*t*$3*3)+0.3*sin(2*PI*t*$3*4.02))*(0.65+0.35*exp(-4*mod(t,0.5)))+0.35*sin(2*PI*60*t)*exp(-18*mod(t,0.5))':d=$2:s=44100" -f lavfi -i "anoisesrc=d=$2:a=$4:c=pink:r=44100" -filter_complex "amix=2:normalize=0,afade=t=out:st=$(($2-2)):d=2" $A $1.wav; }
song s1 90 196 0.05 & song s2 75 147 0.12 & song s3 100 220 0.05 & song s4 80 165 0.2 &
$F -f lavfi -i "anoisesrc=d=14:a=0.5:c=white:r=44100" -af "highpass=300,lowpass=7000,tremolo=f=9:d=0.3,afade=t=out:st=9:d=5" $A clap.wav &
say -o v1.aiff "Thank you very much, good evening everybody. This next one is a song we have been playing for many years. We hope that you like it." &
say -o v2.aiff "Grazie mille. We are going to slow things down a little now. Can I have a bit more guitar in the monitor please? Okay. Here we go." &
wait
for v in v1 v2; do $F -i $v.aiff -af volume=0.5 $A $v.wav; done
cat_() { local out=$1; shift; : > $out.txt; for x in "$@"; do echo "file '$PWD/$x.wav'" >> $out.txt; done; $F -f concat -safe 0 -i $out.txt -c copy $out.wav; }
cat_ loud clap s1 clap v1 s2 clap s3 v2 clap s4 clap & cat_ talk v1 s1 v2 s2 v1 s3 v2 s4 & cat_ solid s1 s2 s3 s4 & wait
C=../Concerts
mkdir -p ../Qta; $F -i talk.wav -i loud.wav -map 0 -map 1 -c:a aac -b:a 128k -disposition:a:1 0 -f mov ../Qta/voice-memo.qta
$F -i loud.wav -af "acompressor=threshold=0.1:ratio=6:makeup=2" -b:a 192k $C/loud.mp3 &
# No noise substitution: every decoder makes up its own noise for it, and split.py compares the sound of two decoders.
$F -i talk.wav -af "volume=-22dB" -c:a aac -b:a 128k -aac_pns 0 $C/quiet-talk.m4a &
$F -i solid.wav -c:a flac $C/solid.flac &
$F -i talk.wav -c:a pcm_s24le $C/talk24.wav &
$F -i loud.wav -ac 1 -ar 22050 $C/mono.aiff &
wait
python3 - <<'E'
import json,subprocess
d={k:float(subprocess.check_output(["ffprobe","-v","error","-show_entries","format=duration","-of","csv=p=0",k+".wav"])) for k in "clap s1 s2 s3 s4 v1 v2".split()}
r={}
for n,seq in {"loud":"clap s1 clap v1 s2 clap s3 v2 clap s4 clap","talk":"v1 s1 v2 s2 v1 s3 v2 s4"}.items():
    t=0;r[n]=[]
    for k in seq.split():
        if k[0]=="s": r[n].append([t,t+d[k]])
        t+=d[k]
json.dump(r,open("../truth.json","w")); print(d)
E
