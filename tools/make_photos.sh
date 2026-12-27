#!/bin/zsh
# Photo textures of the "Textures photo" option (photo.gd), from ambientCG (CC0) archives.
# Run: tools/make_photos.sh <folder holding the unpacked <asset>_1K-JPG.zip, one folder per asset>
# Needs ImageMagick. Per texture, in assets/photos:
# - <name>.jpg: colour x ambient occlusion, each channel brought to a linear mean of 0.4 (photo.gd's
#   MEAN), so that times 1 / 0.4 the game's own colours still set the hue and the brightness;
# - <name>_n.jpg: the OpenGL normal map's x and y in red and green, the roughness in blue.
# ground.jpg and ground_n.jpg hold the terrain's four (grass, sand, rock, snow) as 2 x 2 slices.
set -e
src=${1:?folder of the unpacked archives}
out=${0:a:h}/../assets/photos
mkdir -p $out
size=512

photo() {  # name asset
	local f=$src/$2/$2_1K-JPG c=$(mktemp -d)
	local ao=${f}_AmbientOcclusion.jpg
	[ -f $ao ] || ao="xc:white"
	magick ${f}_Color.jpg \( $ao -resize 1024x1024! \) -compose Multiply -composite \
		-colorspace RGB -resize ${size}x${size}! $c/c.miff
	local m=($(magick $c/c.miff -format '%[fx:0.4/mean.r] %[fx:0.4/mean.g] %[fx:0.4/mean.b]' info:))
	magick $c/c.miff -channel R -evaluate Multiply $m[1] -channel G -evaluate Multiply $m[2] \
		-channel B -evaluate Multiply $m[3] +channel -colorspace sRGB -modulate 100,50 -quality 90 $out/$1.jpg
	magick ${f}_NormalGL.jpg -resize ${size}x${size}! -set colorspace sRGB -separate $c/n_%d.miff
	magick ${f}_Roughness.jpg -resize ${size}x${size}! -set colorspace Gray $c/r.miff
	magick $c/n_0.miff $c/n_1.miff $c/r.miff -set colorspace Gray -combine -set colorspace sRGB \
		-sampling-factor 4:4:4 -quality 90 $out/$1_n.jpg
	/bin/rm -r $c
}

# Lossy in the build (WebP), with mipmaps, never switched to VRAM compression: the smallest download.
import() {  # file importer type extra
	print -r -- "[remap]

importer=\"$2\"
type=\"$3\"

[deps]

source_file=\"res://assets/photos/$1\"

[params]

compress/mode=1
compress/lossy_quality=0.75
compress/normal_map=2
mipmaps/generate=true
detect_3d/compress_to=0
$4" > $out/$1.import
}

for p in "bark Bark012" "planks WoodFloor041" "blocks Bricks112B" "rock Rock030" "plaster Plaster007" \
		"tiles RoofingTiles012A" "leaves Moss002" "moss Ground037" "cloth Carpet016" "fur Fabric084" \
		"metal Metal041B" "grass Grass004" "sand Ground080" "snow Snow010A"; do
	photo ${=p}
done
# boards: the planks a quarter turn round, for what lies along X (benches). The bumps turn too: (x, y) -> (y, -x).
magick $out/planks.jpg -rotate 90 -quality 90 $out/boards.jpg
magick $out/planks_n.jpg -rotate 90 -separate \( -clone 0 -negate \) -delete 0 -swap 1,2 -set colorspace Gray \
	-combine -set colorspace sRGB -sampling-factor 4:4:4 -quality 90 $out/boards_n.jpg
for n in "" _n; do
	magick \( $out/grass$n.jpg $out/sand$n.jpg +append \) \( $out/rock$n.jpg $out/snow$n.jpg +append \) -append \
		-sampling-factor 4:4:4 -quality 90 $out/ground$n.jpg
	/bin/rm $out/grass$n.jpg $out/sand$n.jpg $out/snow$n.jpg
	import ground$n.jpg 2d_array_texture CompressedTexture2DArray $'slices/horizontal=2\nslices/vertical=2'
done
for f in $out/*.jpg(:t); do
	[[ $f == ground* ]] || import $f texture CompressedTexture2D ""
done
