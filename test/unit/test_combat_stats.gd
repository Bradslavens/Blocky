extends GutTest

# M12 — the health/damage model shared by player and enemies. Pure: an
# explicit tick(delta) drives the i-frame window, and take_damage returns
# what happened so callers (nodes) can react without signals.


func test_starts_at_full_hp():
	var stats := CombatStats.new(20)
	assert_eq(stats.hp, 20, "Must start at max HP")
	assert_eq(stats.max_hp, 20, "Max HP must be what was given")
	assert_false(stats.is_dead(), "A fresh entity must be alive")


func test_damage_reduces_hp():
	var stats := CombatStats.new(20)
	var result := stats.take_damage(6)
	assert_eq(result, CombatStats.Hit.DAMAGED, "A plain hit must report DAMAGED")
	assert_eq(stats.hp, 14, "Damage must subtract from HP")


func test_lethal_damage_reports_died_and_clamps_at_zero():
	var stats := CombatStats.new(10)
	var result := stats.take_damage(25)
	assert_eq(result, CombatStats.Hit.DIED, "The killing hit must report DIED")
	assert_eq(stats.hp, 0, "HP must clamp at 0, never go negative")
	assert_true(stats.is_dead(), "Zero HP means dead")


func test_exactly_lethal_damage_dies():
	var stats := CombatStats.new(10)
	assert_eq(stats.take_damage(10), CombatStats.Hit.DIED,
		"Damage equal to remaining HP must kill")


func test_death_latches():
	var stats := CombatStats.new(5)
	stats.take_damage(5)
	var result := stats.take_damage(3)
	assert_eq(result, CombatStats.Hit.BLOCKED, "The dead can't be damaged again")
	assert_eq(stats.hp, 0, "HP must stay at 0 after death")
	assert_true(stats.is_dead(), "Death must be permanent")


func test_iframes_block_an_immediate_second_hit():
	var stats := CombatStats.new(20, 0.5)
	stats.take_damage(5)
	var result := stats.take_damage(5)
	assert_eq(result, CombatStats.Hit.BLOCKED, "Hit during i-frames must be rejected")
	assert_eq(stats.hp, 15, "Blocked hit must not change HP")
	assert_true(stats.is_invulnerable(), "The window must still be open")


func test_iframes_expire_after_their_duration():
	var stats := CombatStats.new(20, 0.5)
	stats.take_damage(5)
	stats.tick(0.5)
	assert_false(stats.is_invulnerable(), "The window must close after its duration")
	assert_eq(stats.take_damage(5), CombatStats.Hit.DAMAGED,
		"A hit after the window must land")
	assert_eq(stats.hp, 10, "The post-window hit must apply damage")


func test_partial_tick_keeps_iframes_open():
	var stats := CombatStats.new(20, 0.5)
	stats.take_damage(5)
	stats.tick(0.2)
	stats.tick(0.2)
	assert_true(stats.is_invulnerable(), "0.4s into a 0.5s window must still block")
	assert_eq(stats.take_damage(5), CombatStats.Hit.BLOCKED,
		"The window must survive partial ticks")


func test_zero_iframe_duration_means_every_hit_lands():
	var stats := CombatStats.new(20)
	stats.take_damage(5)
	assert_eq(stats.take_damage(5), CombatStats.Hit.DAMAGED,
		"Without i-frames, back-to-back hits must both land")
	assert_eq(stats.hp, 10, "Both hits must apply")


func test_fresh_entity_is_not_invulnerable():
	var stats := CombatStats.new(20, 0.5)
	assert_false(stats.is_invulnerable(), "I-frames only start on a hit")
	assert_eq(stats.take_damage(5), CombatStats.Hit.DAMAGED,
		"The first hit must always land")


func test_heal_restores_hp():
	var stats := CombatStats.new(20)
	stats.take_damage(10)
	stats.heal(4)
	assert_eq(stats.hp, 14, "Healing must add HP")


func test_heal_clamps_at_max():
	var stats := CombatStats.new(20)
	stats.take_damage(3)
	stats.heal(100)
	assert_eq(stats.hp, 20, "Healing must not exceed max HP")


func test_heal_cannot_revive_the_dead():
	var stats := CombatStats.new(10)
	stats.take_damage(10)
	stats.heal(5)
	assert_eq(stats.hp, 0, "The dead must stay at 0 HP")
	assert_true(stats.is_dead(), "Healing must not resurrect")


func test_non_positive_damage_does_nothing():
	var stats := CombatStats.new(20, 0.5)
	var result := stats.take_damage(0)
	assert_eq(result, CombatStats.Hit.BLOCKED, "Zero damage must not count as a hit")
	assert_eq(stats.hp, 20, "Zero damage must not change HP")
	assert_false(stats.is_invulnerable(), "A no-op hit must not start i-frames")
	stats.take_damage(-5)
	assert_eq(stats.hp, 20, "Negative damage must not heal")


func test_non_positive_heal_does_nothing():
	var stats := CombatStats.new(20)
	stats.take_damage(5)
	stats.heal(-3)
	assert_eq(stats.hp, 15, "Negative healing must not damage")


func test_lethal_hit_through_open_window_after_expiry():
	# Regression guard for the timer sign: an expired window must never block
	# a killing blow.
	var stats := CombatStats.new(5, 0.3)
	stats.take_damage(2)
	stats.tick(1.0)
	assert_eq(stats.take_damage(5), CombatStats.Hit.DIED,
		"A lethal hit after the window must kill")
