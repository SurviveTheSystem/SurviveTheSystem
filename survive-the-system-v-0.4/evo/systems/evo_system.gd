class_name EvoSystem
extends RefCounted
## Base of every system (metabolism, growth, reproduction...). A world runs its systems in
## order every step (EvoWorld.systems). To add a system: extend this, add it to that list.
##
## Hooks (all optional):
##   tick(w, dt)          once per world step
##   on_birth(w, i)       an agent was just spawned (slot i)
##   on_death(w, i)       an agent just died (became a corpse)

var name := "system"

## How often this system handles each agent, in steps: each agent on its own step (the work
## is spread evenly), with that much more time. 1 = every step. Tunable in the lab's
## Settings when `every_label` isn't empty.
var every := 1
var every_label := ""


func tick(_w: EvoWorld, _dt: float) -> void:
	pass


func on_birth(_w: EvoWorld, _i: int) -> void:
	pass


func on_death(_w: EvoWorld, _i: int) -> void:
	pass
