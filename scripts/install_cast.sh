#!/bin/sh
# Install (or remove) the converted characters as loose files in a game data folder.
# Loose files in <data>/3do override the GOB archives; nothing original is changed.
#
#   scripts/install_cast.sh                 install every model in hd/models_ja into gamedata/jk1
#   scripts/install_cast.sh ky st io        install just these
#   scripts/install_cast.sh --remove        remove all installed models (back to the 1997 cast)
#   DATA=gamedata/capture scripts/install_cast.sh ...   another data folder (captures)
#   GAME=mots scripts/install_cast.sh       Mysteries of the Sith (gamedata/mots; see below)
set -e
cd "$(dirname "$0")/.."
DATA="${DATA:-gamedata/jk1}"
[ "${GAME:-}" = "mots" ] && [ "$DATA" = "gamedata/jk1" ] && DATA="gamedata/mots"

if [ "$1" = "--remove" ]; then
    for d in hd/models_ja/*/; do
        n=$(basename "$d")
        rm -f "$DATA/3do/$n.3do" "$DATA/3do/$n.skn"
        for m in "$d"mat/*.mat; do [ -f "$m" ] && rm -f "$DATA/3do/mat/$(basename "$m")"; done
    done
    for w in hd/models_ja/weapons/*.3do hd/models_ja/weapons_mots/*.3do hd/models_ja/fp_mots/*.3do hd/models_ja/fp_mots/*.skn hd/models_ja/saber/*.3do hd/models_ja/fp/*.3do hd/models_ja/fp/*.skn hd/models_ja/fp_jke/*.3do hd/models_ja/tp_jke/*.3do; do [ -f "$w" ] && rm -f "$DATA/3do/$(basename "$w")"; done
    echo "removed converted models from $DATA/3do"
    exit 0
fi

mkdir -p "$DATA/3do/mat"
# HD textures for the characters live in the HD pack folder; make sure the data folder sees it.
[ -e "$DATA/jkgm" ] || ln -s "$PWD/hd/jkgm" "$DATA/jkgm"
names="$*"
[ -n "$names" ] || names=$(ls hd/models_ja | grep -v '^weapons$\|^weapons_mots$\|^fp_mots$\|^fp$\|^fp_jke$\|^tp_jke$\|^saber$')
# Mysteries of the Sith's own characters (Mara) only go into MotS.
MOTS_ONLY="mj"
if [ "${GAME:-}" != "mots" ] && [ -z "$*" ]; then
    for m in $MOTS_ONLY; do names=$(echo "$names" | grep -v "^$m\$"); done
fi

# Mysteries of the Sith (GAME=mots, data in gamedata/mots unless DATA says otherwise): the
# characters it shares with Jedi Knight are the same models (skeleton, rest pose, vertices), so
# the converted ones drop in, with the weapon and saber pickups. Third-person weapons replace the
# player's hand mesh and include a 1997 hand, so the handless ones (and the new saber hilt) go in
# only with our skinned Mara (mj), who has her own hands: Jedi Knight's ten (shared, identical
# files) and MotS's own five (tools/strip_weapon_hands.py --mots). Not Kyle's first-person arms:
# Mara has her own view models (bryv_m.3do ...).
if [ "${GAME:-}" = "mots" ]; then
    mkdir -p "$DATA/3do/mat"
    [ -e "$DATA/jkgm" ] || ln -s "$PWD/hd/jkgm" "$DATA/jkgm"
    count=0
    for n in $names; do
        d="hd/models_ja/$n"
        [ -f "$d/$n.3do" ] && [ -f "$d/$n.skn" ] || continue
        cp "$d/$n.3do" "$d/$n.skn" "$DATA/3do/"
        cp "$d"/mat/*.mat "$DATA/3do/mat/"
        count=$((count + 1))
    done
    for p in hd/models_ja/saber/sab0.3do hd/models_ja/saber/sabp.3do hd/models_ja/tp_jke/*p.3do; do
        [ -f "$p" ] && cp "$p" "$DATA/3do/"
    done
    cp hd/models_ja/saber/mat/*.mat hd/models_ja/tp_jke/mat/*.mat "$DATA/3do/mat/" 2>/dev/null || true
    if printf '%s\n' $names | grep -qx mj && [ -f "$DATA/3do/mj.skn" ]; then
        cp hd/models_ja/weapons/*.3do hd/models_ja/weapons_mots/*.3do "$DATA/3do/"
        cp hd/models_ja/saber/sabg.3do "$DATA/3do/"
        echo "installed the handless third-person weapons and the new saber hilt for Mara"
    fi
    # First person: Kyle (the player in s1l1-s1l4) uses Jedi Knight's view models (bryv.3do ...,
    # identical files), so our Kyle arms; Mara uses her own (bryv_m.3do ..., tools/make_fp_hands.py
    # --mots). bowv and cbnv are shared by both in MotS and get Mara's arms (she plays most of it).
    if printf '%s\n' $names | grep -qx ky && [ -f hd/models_ja/fp/bryv.3do ]; then
        cp hd/models_ja/saber/sabv.3do hd/models_ja/fp/*.3do hd/models_ja/fp/*.skn "$DATA/3do/"
        cp hd/models_ja/fp/mat/*.mat hd/models_ja/saber/mat/*.mat "$DATA/3do/mat/"
        echo "installed Kyle's first-person arms"
    fi
    if printf '%s\n' $names | grep -qx mj && [ -f hd/models_ja/fp_mots/bryv_m.3do ]; then
        cp hd/models_ja/fp_mots/*.3do hd/models_ja/fp_mots/*.skn "$DATA/3do/"
        cp hd/models_ja/fp_mots/mat/*.mat "$DATA/3do/mat/"
        echo "installed Mara's first-person arms"
    fi
    echo "installed $count character(s) and the weapon/saber pickups into $DATA/3do (Mysteries of the Sith)"
    exit 0
fi
count=0
for n in $names; do
    d="hd/models_ja/$n"
    if [ ! -f "$d/$n.3do" ] || [ ! -f "$d/$n.skn" ]; then
        echo "skip $n (not converted)"
        continue
    fi
    cp "$d/$n.3do" "$d/$n.skn" "$DATA/3do/"
    cp "$d"/mat/*.mat "$DATA/3do/mat/"
    count=$((count + 1))
done
# The new Kyle has his own hands: use the third-person weapon models without the 1997 hand
# (tools/strip_weapon_hands.py).
case " $names " in *" ky "*)
    if [ -d hd/models_ja/weapons ]; then cp hd/models_ja/weapons/*.3do "$DATA/3do/"; echo "installed handless weapon models"; fi;;
esac
# The lightsaber (tools/make_hilt.py): third-person, first-person and pickup models.
case " $names " in *" saber "*|*" ky "*)
    if [ -f hd/models_ja/saber/sabg.3do ]; then cp hd/models_ja/saber/*.3do "$DATA/3do/"; cp hd/models_ja/saber/mat/*.mat "$DATA/3do/mat/"; echo "installed the new lightsaber"; fi;;
esac
# First-person arms (after the saber: its sabv has both the new hilt and the new arms)
# First-person arms (tools/make_fp_hands.py): Kyle's gloves and sleeves on every view model.
case " $names " in *" fp "*|*" ky "*)
    if [ -f hd/models_ja/fp/bryv.3do ]; then cp hd/models_ja/fp/*.3do hd/models_ja/fp/*.skn "$DATA/3do/"; cp hd/models_ja/fp/mat/*.mat "$DATA/3do/mat/"; echo "installed first-person arms"; fi;;
esac
# First-person weapons from JK Enhanced with Kyle's arms (tools/make_fp_hands.py --jke), over
# the 1997 guns above: scripts/install_cast.sh fp_jke
case " $names " in *" fp_jke "*)
    if [ -f hd/models_ja/fp_jke/bryv.3do ]; then cp hd/models_ja/fp_jke/*.3do hd/models_ja/fp_jke/*.skn "$DATA/3do/"; cp hd/models_ja/fp_jke/mat/*.mat "$DATA/3do/mat/"; echo "installed JK Enhanced first-person weapons"; fi;;
esac
echo "installed $count model(s) into $DATA/3do"
# Third-person and pickup weapons from JK Enhanced (tools/jke_tp_weapons.py), over the
# handless 1997 guns above: scripts/install_cast.sh tp_jke
case " $names " in *" tp_jke "*)
    if [ -f hd/models_ja/tp_jke/bryg.3do ]; then cp hd/models_ja/tp_jke/*.3do "$DATA/3do/"; cp hd/models_ja/tp_jke/mat/*.mat "$DATA/3do/mat/"; echo "installed JK Enhanced third-person and pickup weapons"; fi;;
esac
