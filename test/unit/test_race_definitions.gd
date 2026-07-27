extends GutTest

# M19 — the race data table. Pure: a total lookup from a race id to its stat
# multipliers and appearance. Races lean the character's stats (hp/speed/damage)
# and set the body's look; class (M20) is the bigger combat identity. Feeds the
# CharacterStats aggregator (M21), so the numbers here are multipliers on a base.

const REQUIRED_KEYS := ["name", "hp_mult", "speed_mult", "damage_mult", "color", "size_scale"]

# Multipliers lean; they must not dominate. A race outside this band would swamp
# class and level choices, which is the opposite of the intent.
const MULT_MIN := 0.5
const MULT_MAX := 2.0


func _all() -> Array:
	return RaceDefinitions.all_races()


func test_there_are_several_races_to_pick():
	assert_gt(_all().size(), 1, "Character creation needs more than one race to choose from")


func test_race_ids_are_distinct():
	var seen := {}
	for id: int in _all():
		assert_false(seen.has(id), "Race id %d is listed twice" % id)
		seen[id] = true


func test_every_race_has_the_required_fields():
	for id: int in _all():
		var def := RaceDefinitions.definition_for(id)
		for key: String in REQUIRED_KEYS:
			assert_true(def.has(key), "Race %d is missing '%s'" % [id, key])


func test_field_types_are_right():
	for id: int in _all():
		var def := RaceDefinitions.definition_for(id)
		assert_typeof(def["name"], TYPE_STRING, "name must be a String")
		assert_typeof(def["hp_mult"], TYPE_FLOAT, "hp_mult must be a float")
		assert_typeof(def["speed_mult"], TYPE_FLOAT, "speed_mult must be a float")
		assert_typeof(def["damage_mult"], TYPE_FLOAT, "damage_mult must be a float")
		assert_true(def["color"] is Color, "color must be a Color")
		assert_typeof(def["size_scale"], TYPE_FLOAT, "size_scale must be a float")


func test_names_are_non_empty_and_distinct():
	var seen := {}
	for id: int in _all():
		var race_name: String = RaceDefinitions.definition_for(id)["name"]
		assert_false(race_name.is_empty(), "Race %d has an empty name" % id)
		assert_false(seen.has(race_name), "Race name '%s' is used twice" % race_name)
		seen[race_name] = true


func test_multipliers_stay_in_a_sane_band():
	for id: int in _all():
		var def := RaceDefinitions.definition_for(id)
		for key: String in ["hp_mult", "speed_mult", "damage_mult"]:
			assert_between(def[key], MULT_MIN, MULT_MAX,
				"Race %d's %s (%s) is outside the lean band" % [id, key, def[key]])


func test_size_scale_is_positive_and_sane():
	for id: int in _all():
		var scale: float = RaceDefinitions.definition_for(id)["size_scale"]
		assert_between(scale, 0.5, 1.5, "Race %d's size_scale is implausible" % id)


func test_human_is_the_neutral_baseline():
	# CharacterStats treats the human as the un-modified base, so its multipliers
	# must be exactly 1.0 or the "base" build isn't actually the base.
	var human := RaceDefinitions.definition_for(RaceDefinitions.RACE_HUMAN)
	assert_eq(human["hp_mult"], 1.0, "Human hp must be the neutral 1.0")
	assert_eq(human["speed_mult"], 1.0, "Human speed must be the neutral 1.0")
	assert_eq(human["damage_mult"], 1.0, "Human damage must be the neutral 1.0")


func test_races_actually_differ():
	# A table where every race is identical is decorative. At least one stat must
	# vary across the roster.
	var hps := {}
	for id: int in _all():
		hps[RaceDefinitions.definition_for(id)["hp_mult"]] = true
	assert_gt(hps.size(), 1, "Races must differ in at least their hp leaning")


func test_lookup_is_total_with_a_fallback():
	# An unknown id (e.g. from a corrupt save) must return a usable definition,
	# not crash — same discipline as the biome->enemy mapping.
	var def := RaceDefinitions.definition_for(9999)
	for key: String in REQUIRED_KEYS:
		assert_true(def.has(key), "Fallback definition is missing '%s'" % key)


func test_lookup_is_deterministic():
	var a := RaceDefinitions.definition_for(RaceDefinitions.RACE_DWARF)
	var b := RaceDefinitions.definition_for(RaceDefinitions.RACE_DWARF)
	assert_eq(a, b, "The same race id must always return the same definition")
