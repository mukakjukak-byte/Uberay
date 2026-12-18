class_name Sucker
extends RefCounted
## Всё, что всасывает грязь: игрок и роботы-помощники.

var x := 0.0
var z := 0.0
var heading := 0.0
var radius := 0.5        # радиус всасывания
var body_r := 0.4        # радиус корпуса
var power := 1           # максимальный «размер» предмета
var cap := 600.0         # вместимость бака (INF для помощников)
var bin := 0.0           # сколько уже в баке
var pending := 0.0       # летит в бак прямо сейчас
var active := true
var blocked_level := 0   # встретили предмет крупнее, чем можем
var full := false        # бак полон
var on_collect: Callable # (kind: int, units: int)

# для помощников
var model: Node3D
var path := PackedVector2Array()
var path_i := 0
var retarget_t := 0.0
var stuck_t := 0.0
var last_pos := Vector2.ZERO
var speed := 1.3


func space_left() -> float:
	return cap - bin - pending
