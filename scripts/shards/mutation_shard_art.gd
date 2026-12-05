class_name MutationShardArt
extends RefCounted

# ---------------------------------------------------------------------------
# MutationShardArt: the original, procedural pixel art of the Mutation Shards
# (no external or paid asset). Four hand-drawn silhouettes, one per value
# tier, so value reads from SHAPE and SIZE, never from colour alone:
#   0 sliver   (< 4 XP)    a single thin crystal splinter
#   1 shard    (4-14 XP)   a crystal with a broken side splinter
#   2 cluster  (15-59 XP)  three infected crystals on one root
#   3 mass     (>= 60 XP)  a fleshy mass with three crystal spikes (boss
#                          rewards, merged crowds)
# Palette: a dark outline, infected violet-magenta tissue/crystal with pale
# highlights and one or two sickly yellow-green vein pixels. Deliberately
# not the green of the Cure pickups.
#
# The images are built ONCE per process and cached (like PixelShadows'
# textures), nearest-filtered by the materials that use them. Callers must
# treat the returned textures as immutable.
# ---------------------------------------------------------------------------

# World metres per art pixel (the enemy pixel sprites use a comparable scale).
const PIXEL_SIZE := 0.055
const PALETTE := {
	"o": Color(0.13, 0.04, 0.12, 1.0),
	"d": Color(0.42, 0.08, 0.31, 1.0),
	"f": Color(0.73, 0.2, 0.56, 1.0),
	"c": Color(0.93, 0.46, 0.79, 1.0),
	"h": Color(1.0, 0.88, 0.97, 1.0),
	"g": Color(0.78, 0.86, 0.32, 1.0),
}
const SHAPES := [
	[
		"...o...",
		"..oho..",
		"..ocfo.",
		".ocffo.",
		".ocfdo.",
		".ofgdo.",
		"..ofdo.",
		"..odo..",
		"...o...",
	],
	[
		".....o...",
		"....oho..",
		"....ocfo.",
		"...ocffo.",
		".o.ocfdo.",
		"ohoocgdo.",
		"ocfofddo.",
		"ocfdffdo.",
		".ofddddo.",
		"..oddoo..",
		"...oo....",
	],
	[
		"......o.....",
		".....oho....",
		"..o..ocfo...",
		".oho.ocfo...",
		".ocfoocffoo.",
		".ocfoocgdoho",
		"ocfdoofddoco",
		"ofddoffddofo",
		".oddfddddfdo",
		"..odddgdddo.",
		"...oddddoo..",
		"....oooo....",
	],
	[
		".......o.......",
		"......oho......",
		"...o..ocfo..o..",
		"..oho.ocfo.oho.",
		"..ocfoocfdooco.",
		".ocfdoocgdoofdo",
		"ocfddoffddofddo",
		"ofdddfddddfddgo",
		"odddgddcfdddddo",
		"oddddddfddgdddo",
		".odgdddddddddo.",
		"..oddddgdddoo..",
		"...odddddddo...",
		"....oodddoo....",
		"......ooo......",
	],
]

static var _textures: Array[Texture2D] = []


static func tier_count() -> int:
	return SHAPES.size()


static func pixel_dimensions(tier: int) -> Vector2i:
	var rows: Array = SHAPES[clampi(tier, 0, SHAPES.size() - 1)]
	return Vector2i(String(rows[0]).length(), rows.size())


static func world_size(tier: int) -> Vector2:
	return Vector2(pixel_dimensions(tier)) * PIXEL_SIZE


static func texture_for(tier: int) -> Texture2D:
	if _textures.is_empty():
		for index in range(SHAPES.size()):
			_textures.append(_build(SHAPES[index]))
	return _textures[clampi(tier, 0, _textures.size() - 1)]


static func opaque_pixels(tier: int) -> int:
	# Diagnostics for the visual fixture: how many art pixels are drawn.
	var count := 0
	for row: String in SHAPES[clampi(tier, 0, SHAPES.size() - 1)]:
		for index in range(row.length()):
			if PALETTE.has(row[index]):
				count += 1
	return count


static func _build(rows: Array) -> Texture2D:
	var width := String(rows[0]).length()
	var image := Image.create(width, rows.size(), false, Image.FORMAT_RGBA8)
	image.fill(Color(0.0, 0.0, 0.0, 0.0))
	for y in range(rows.size()):
		var row: String = rows[y]
		for x in range(mini(width, row.length())):
			var key := row[x]
			if PALETTE.has(key):
				image.set_pixel(x, y, PALETTE[key])
	return ImageTexture.create_from_image(image)
