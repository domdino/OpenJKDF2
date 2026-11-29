#!/bin/sh
# Capture the standard showcase views, for 1997-vs-remaster comparisons (docs/screenshots).
#   scripts/capture_showcase.sh orig     the real 1997 game (CAPTURE_ORIGINAL=1)
#   scripts/capture_showcase.sh remaster the full remaster preset with HD textures (the Metal app)
#   scripts/capture_showcase.sh remaster VIEW ...   just these views
# Output: logs/captures/show-<mode>-<view>.png
cd "$(dirname "$0")/.."
MODE="$1"; shift
VIEWS="${*:-nar1p nar3p hangar sarris boc yun cargo tower fuel barons saber}"
for v in $VIEWS; do
    MAP=""; CAM=0; WARP=""; WEAPON=""
    case $v in
        nar1p)  MAP=01narshadda.jkl ;;
        nar3p)  MAP=01narshadda.jkl; CAM=1 ;;
        hangar) MAP=12escape.jkl; CAM=1 ;;
        sarris) MAP=17asarris.jkl; WARP="2.6106 -0.5464 2.0590 0 135 0" ;;
        boc)    MAP=20aboc.jkl ;;
        yun)    MAP=07yun.jkl ;;
        cargo)  MAP=10cargo.jkl; WARP="-3.1100 14.0600 1.6903 25 0 0" ;;
        tower)  MAP=14tower.jkl ;;
        fuel)   MAP=09fuelstation.jkl ;;
        barons) MAP=06abarons.jkl ;;
        maw)    MAP=15maw.jkl ;;
        ascend) MAP=18ascend.jkl ;;
        house)  MAP=04escapehouse.jkl ;;
        narpit) MAP=01narshadda.jkl; WARP="11.4 -0.2 5.0 -25 0 0" ;;
        saber)  MAP=01narshadda.jkl; WEAPON=10; export CAPTURE_CMDS=red5 ;;
        katarn) MAP=03katarn.jkl; WARP="4.2 -0.6 -0.42 0 -40 0"; export CAPTURE_CMDS=eriamjh ;;   # the grass
        storm)  MAP=17asarris.jkl ;;                                                      # rain at the Sarris start
        bank)   MAP=10cargo.jkl; WARP="-2.968 10.345 1.436 0 180.0 0"; export CAPTURE_CMDS=eriamjh ;;   # computer banks
        *) echo "unknown view $v"; continue ;;
    esac
    if [ "$MODE" = "orig" ]; then
        CAPTURE_ORIGINAL=1 CAPTURE_MAP=$MAP CAPTURE_CAMERA=$CAM CAPTURE_WARP="$WARP" CAPTURE_WEAPON="$WEAPON" CAPTURE_FRAMES=30 \
            scripts/capture.sh show-orig-$v | grep -o "avg_fps=[0-9.]*" | sed "s/^/$v /"
    else
        CAPTURE_MAP=$MAP CAPTURE_CAMERA=$CAM CAPTURE_WARP="$WARP" CAPTURE_WEAPON="$WEAPON" CAPTURE_FRAMES=30 \
            CAPTURE_BIN=metal scripts/capture.sh show-remaster-$v remaster=1 r_enableTextureFilter=1 | grep -o "avg_fps=[0-9.]*" | sed "s/^/$v /"
    fi
    unset CAPTURE_DELAY CAPTURE_CMDS
done
