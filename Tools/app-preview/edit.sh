#!/bin/zsh
# edit.sh <folder with the takes of shoot.sh> <film.mp4>: cuts the takes into the App Store preview for the Mac and checks the result.
# Apple asks for 1920 x 1080, 15 to 30 seconds, at most 30 pictures a second and 500 MB, H.264 up to High 4.0 at 10 to 12 Mbps, and
# stereo AAC of 256 kbps: https://developer.apple.com/help/app-store-connect/reference/app-information/app-preview-specifications/
setopt err_exit
here=${0:A:h}; takes=${1:A}; film=${2:A}; beat=0.6; mix=0.4
scenes=(perspective light steps pose drape page studio)
beats=(7 8 8 8 6 8 4)
pace=(4 4 1 4 4 1 1)      # as in shoot.sh
captions=(
  "See the *perspective* in every form" "Move the *light*. See it as a *drawing*." "Follow every step, *stroke by stroke*"
  "*Pose* a figure. Lock a hand, move the rest." "*Drape* cloth in any colour" "Photograph your page. See what to *improve*."
  "*Vellum.* Learn to see, learn to draw."
)
[[ $takes/pieces -nt $here/pieces.swift ]] || swiftc -O -suppress-warnings $here/pieces.swift -o $takes/pieces
$takes/pieces $takes ${(j:,:)beats} $captions

n=$#scenes; inputs=(); graph=""; at=0
for i in {1..$n}; do
  s=$scenes[$i]
  begins=$(( $(grep -h 'demo begins' $takes/$s.log | cut -d' ' -f3) - $(grep -h 'film begins' $takes/$s.txt | cut -d' ' -f3) ))
  long=$(( beats[i] * beat + (i < n ? mix : 0) ))
  inputs+=(-ss $begins -i $takes/$s.mov)
  graph+="[$((i - 1)):v]setpts=(PTS-STARTPTS)/$pace[$i],fps=30,scale=1536:864:flags=lanczos:out_color_matrix=bt709:out_range=tv,tpad=stop_mode=clone:stop_duration=2,trim=duration=$long,setpts=PTS-STARTPTS,format=yuv444p,settb=1/30[v$i];"
done
# The window dissolves from scene to scene. The ground stands still, and each caption goes before the next one comes.
last=v1
for i in {2..$n}; do
  at=$(( at + beats[i - 1] * beat ))
  graph+="[$last][v$i]xfade=transition=fade:duration=$mix:offset=${at}[x$i];"; last=x$i
done
total=$(( at + beats[n] * beat ))
inputs+=(-loop 1 -framerate 30 -i $takes/mask.png -loop 1 -framerate 30 -i $takes/ground.png)
graph+="[$n:v]format=gray[mask];[$last][mask]alphamerge[window];[$((n + 1)):v][window]overlay=192:172:format=auto[c0];"
at=0
for i in {1..$n}; do
  inputs+=(-loop 1 -framerate 30 -t $total -i $takes/caption$((i - 1)).png)
  end=$(( at + beats[i] * beat ))
  # The first caption is there at once, and the last one stays.
  fades="format=rgba"; (( i > 1 )) && fades+=",fade=in:st=$((at + 0.2)):d=0.25:alpha=1"; (( i < n )) && fades+=",fade=out:st=$((end - 0.05)):d=0.2:alpha=1"
  graph+="[$((n + 1 + i)):v]${fades}[t$i];[c$((i - 1))][t$i]overlay=0:0:format=auto:enable='between(t,$at,$((end + 0.2)))'[c$i];"
  at=$end
done
graph+="[c$n]fade=out:st=$((total - 0.4)):d=0.4:color=0xE9E1D1,format=yuv420p[film]"
mkdir -p ${film:h}
ffmpeg -v error -y $inputs -i $takes/music.wav -filter_complex $graph -map "[film]" -map $((2 * n + 2)):a -t $total \
  -c:v libx264 -preset slow -profile:v high -level 4.0 -b:v 11M -maxrate 11.5M -bufsize 11M -x264-params nal-hrd=vbr:filler=1 -g 60 -r 30 \
  -color_primaries bt709 -color_trc bt709 -colorspace bt709 -color_range tv -af "loudnorm=I=-16:TP=-1.5:LRA=11" -c:a aac_at -aac_at_mode cbr -b:a 256k -ar 48000 -ac 2 \
  -movflags +faststart -metadata title="Vellum" $film
ffprobe -v error -show_entries stream=codec_name,profile,level,width,height,pix_fmt,field_order,r_frame_rate,bit_rate,sample_rate,channels:format=duration,size,bit_rate -of default=nw=1 $film
(( $(ffprobe -v error -show_entries format=duration -of csv=p=0 $film) < 30 && $(stat -f %z $film) < 500000000 )) || { echo "too long or too large"; exit 1 }
