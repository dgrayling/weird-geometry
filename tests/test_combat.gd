extends SceneTree
## Run: godot --headless --path . -s tests/test_combat.gd
## (headless so real mouse/keyboard input cannot interfere)
## Drives the real game: shooting, enemy fire, AI movement and death.

const KMath = preload("res://scripts/geometry/kmath.gd")
const Body = preload("res://scripts/actors/body.gd")
const Enemy = preload("res://scripts/actors/enemy.gd")

var main: Node
var combat: Node
var frame := 0
var phase_start := 0
var failures := 0
var region := 0


func _initialize() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func check(cond: bool, msg: String) -> void:
	print(("ok   " if cond else "FAIL ") + msg)
	if not cond:
		failures += 1


## Keep only enemy 0, standing `d` in front of the player and facing them.
func stage_duel(d: float) -> Object:
	var p = main.player
	# Back at the start tile centre, facing away from the gate (+x): the rest
	# of the start tile is guaranteed empty.
	p.G = KMath.rot_y(PI / 2.0)
	p.h = p.eye
	p.pitch = 0.0
	for i in range(1, combat.enemies.size()):
		combat.enemies[i].state = Enemy.State.DEAD
		combat.enemies[i].dead_timer = -1e9
	var e = combat.enemies[0]
	e.spawn(p.s, p.G * KMath.translation(p.s, Vector3.FORWARD, d) * KMath.rot_y(PI))
	return e


func _process(_delta: float) -> bool:
	frame += 1
	if main.combat == null:
		return false
	combat = main.combat
	var p = main.player
	var e = combat.enemies[0] if combat.enemies.size() > 0 else null
	match frame:
		10:
			main.enter_region(region, false)
			main._args["peace"] = "1"
		12:
			stage_duel(0.45)
			main._args["autofire"] = "1"
		60:
			main._args.erase("autofire")
			check(not e.alive(), "region %d: player shoots a drone dead" % region)
			check(combat.kills == 1, "region %d: kill counted (%d)" % [region, combat.kills])
		70:
			# Enemy fire: a live drone in view, peace off, grace over.
			stage_duel(0.45)
			combat._grace = 0.0
			main._args.erase("peace")
			p.health = 100
		400:
			check(p.health < 100, "region %d: drone shoots back (health %d)" % [region, p.health])
			# AI roam: revive everyone, no firing, let them wander.
			main._args["peace"] = "1"
			for x in combat.enemies:
				combat._respawn(x, 1.0)
			phase_start = frame
		401:
			for x in combat.enemies:
				x.set_meta("start", x.foot())
		1000:
			var moved := 0
			var stuck_inside := 0
			for x in combat.enemies:
				if KMath.dist(x.s, x.foot(), x.get_meta("start")) > 0.15:
					moved += 1
				x.update_near(main.colliders, -5)
				var m := KMath.sin_k(x.s, x.radius * 0.5)
				for c in x._near:
					if c.kind != "gate" and c.h1 > 0.031 and Body._inside(c.funcs, x.foot(), -m):
						stuck_inside += 1
			check(moved >= combat.enemies.size() - 1, "region %d: drones roam (%d/%d moved)" % [region, moved, combat.enemies.size()])
			check(stuck_inside == 0, "region %d: no drone inside a wall (%d)" % [region, stuck_inside])
			# Death: lethal damage -> respawn at the region start + reset.
			combat.kills = 3
			combat._player_hurt(500)
		1300:
			check(p.health == 100, "region %d: player death respawns at full health" % region)
			check(combat.kills == 0, "region %d: kills reset on death" % region)
			region += 1
			if region < 3:
				frame = 9
			else:
				print("combat tests: %d failures" % failures)
				quit(1 if failures > 0 else 0)
	return false
