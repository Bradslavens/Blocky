class_name RaceDefinitions
extends RefCounted

## The race data table. Pure — no Node, no scene tree. A total lookup from a
## race id to its stat multipliers and body appearance, feeding the
## CharacterStats aggregator (M21).
##
## Race LEANS the character; class is the bigger identity. So the numbers here
## are gentle multipliers on a base (roughly 0.85–1.2), and the HUMAN is the
## exact neutral 1.0 baseline — CharacterStats builds every character from the
## base and applies these on top, so "base build" must literally mean human.
##
## Appearance is a body color and a size_scale applied to the player capsule, so
## an elf reads as tall-and-slim and a dwarf as short-and-stocky at a glance.

## Race ids. Stable — a saved character stores one of these, so their integer
## values must not be reshuffled later.
const RACE_HUMAN := 0
const RACE_DWARF := 1
const RACE_ELF := 2
const RACE_ORC := 3


## Every selectable race id, in menu order. The human leads because it is the
## neutral default a fresh game starts from.
static func all_races() -> Array:
	return [RACE_HUMAN, RACE_DWARF, RACE_ELF, RACE_ORC]


## The definition for a race id. Total: an unknown id (a corrupt save, a removed
## race) falls back to the human rather than returning an empty dictionary that
## would break stat derivation downstream.
static func definition_for(race_id: int) -> Dictionary:
	match race_id:
		RACE_DWARF:
			# Short, tough, and a touch slow — the classic tank body.
			return {
				"name": "Dwarf",
				"hp_mult": 1.2,
				"speed_mult": 0.9,
				"damage_mult": 1.0,
				"color": Color(0.62, 0.47, 0.34),
				"size_scale": 0.85,
			}
		RACE_ELF:
			# Tall, quick, fragile — trades durability for speed.
			return {
				"name": "Elf",
				"hp_mult": 0.85,
				"speed_mult": 1.15,
				"damage_mult": 1.0,
				"color": Color(0.80, 0.83, 0.66),
				"size_scale": 1.12,
			}
		RACE_ORC:
			# Big and hard-hitting, a little heavy on its feet.
			return {
				"name": "Orc",
				"hp_mult": 1.1,
				"speed_mult": 0.95,
				"damage_mult": 1.15,
				"color": Color(0.42, 0.58, 0.36),
				"size_scale": 1.15,
			}
		_:
			# Human, and the fallback for any unknown id: the neutral 1.0 baseline
			# CharacterStats derives everything else from.
			return {
				"name": "Human",
				"hp_mult": 1.0,
				"speed_mult": 1.0,
				"damage_mult": 1.0,
				"color": Color(0.85, 0.62, 0.52),
				"size_scale": 1.0,
			}
