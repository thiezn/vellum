#!/bin/zsh
# shoot.sh <Vellum.app> <folder> [scenes]: films the scenes of the App Store preview, one after another.
# The app must be a debug build (Tools/check.sh mac). Give it a copy with its own bundle identifier, so that no private journal is
# in sight. The window has to stay in front while a scene is filmed, so leave the Mac alone for two minutes and look at every take.
here=${0:A:h}; app=${1:A}; out=${2:A}; shift 2
mkdir -p $out
[[ $out/record -nt $here/record.swift ]] || swiftc -O -parse-as-library -suppress-warnings $here/record.swift -o $out/record || exit 1
journal=(-sampleJournal YES -open entry -entryShows Feedback -samplePage perspective.boxes.1)
typeset -A ready arguments pace
ready=(perspective 5 light 5 steps 6 pose 12 drape 17 page 12 studio 5)
# Scenes in the lab are acted out four times slower, so that every picture of the moving scene can be a good one.
pace=(perspective 4 light 4 steps 1 pose 4 drape 4 page 1 studio 1)
arguments=(
  perspective "-open lab:solids" light "-open lab:solids -panel light -medium pencil" steps "-open drill:perspective.places.2 -medium chalks"
  pose "-open lab:figure" drape "-open lab:solids" page "$journal" studio ""
)
(( $# )) || set -- perspective light steps pose drape page studio
for scene in $@; do
  # Through the system, so that the app may come to the front, also from an editor that fills the screen.
  : > $out/$scene.log
  open -n -F $app --stderr $out/$scene.log --args -ApplePersistenceIgnoreState YES -AppleLocale en_US -AppleLanguages "(en)" -demo $scene -demoAfter ${ready[$scene]} -demoPace ${pace[$scene]} ${=arguments[$scene]}
  sleep 0.5; pid=$(pgrep -n -f "^$app/Contents/MacOS/Vellum")
  sleep $(( ${ready[$scene]} - 2 ))
  rm -f $out/$scene.mov
  $out/record $pid $out/$scene.mov $(( 5.2 * ${pace[$scene]} + 2 )) > $out/$scene.txt
  kill $pid; while kill -0 $pid 2>/dev/null; do sleep 0.1; done
  echo "$scene: $(grep -h 'pictures\|dropped' $out/$scene.txt | tail -1), begins at $(( $(grep -h 'demo begins' $out/$scene.log | cut -d' ' -f3) - $(grep -h 'film begins' $out/$scene.txt | cut -d' ' -f3) )) s $(grep -h late $out/$scene.log)"
done
