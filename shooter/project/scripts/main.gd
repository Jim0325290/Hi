extends Node3D
## 水豚槍戰 Godot 原型
## 外觀比照網頁版：彩色主大廳、綠色中央地毯、紅藍決鬥墊、穿隊服的水豚、
## 溫泉競技場（青色水池、木平台、橘色屋頂）。全部 Godot 原生低面數模型。
## 預設 OpenGL Compatibility；未來與網頁版共用 Go + WebSocket 伺服器（見 net_config.gd）。

const NetConfigScript := preload("res://scripts/net_config.gd")

const LOBBY_POS := Vector3(0, 1.2, 13)
const TRAINING_POS := Vector3(-70, 1.2, 13)
const ARENA_PLAYER_POS := Vector3(58, 1.2, 0)
const ARENA_AI_POS := Vector3(84, 1.2, 0)

const WEAPONS := [
	{"name": "突擊步槍", "damage": 16, "rate": 0.11, "mag": 30, "reload": 1.5, "auto": true, "range": 90.0},
	{"name": "手槍", "damage": 22, "rate": 0.28, "mag": 12, "reload": 1.1, "auto": false, "range": 70.0},
	{"name": "近戰球棒", "damage": 45, "rate": 0.45, "mag": 999, "reload": 0.0, "auto": false, "range": 2.6},
]

var player: CharacterBody3D
var camera: Camera3D
var viewmodel: Node3D
var yaw := 0.0
var pitch := 0.0
var velocity_y := 0.0
var player_hp := 100
var weapon_index := 0
var ammo := [30, 12, 999]
var reloading := false
var shoot_cooldown := 0.0
var mouse_held := false

# 手機觸控（只有手機觸控才有官方自瞄與自動射擊；電腦版完全沒有）
var touch_mode := false
var joy_vector := Vector2.ZERO
var joy_touch_id := -1
var joy_origin := Vector2.ZERO
var aim_touch_id := -1
var touch_fire_held := false
var touch_jump_held := false
var aim_assist_enabled := true
var auto_shoot_enabled := false
var auto_shoot_timer := 0.0
var joy_base: Panel
var joy_knob: Panel
var auto_shoot_button: Button
var aim_assist_button: Button

var mode := "lobby" # lobby / training / arena
var training_score := 0
var player_score := 0
var ai_score := 0
var message_timer := 0.0
var interact_points: Array = []
var targets: Array = []
var npcs: Array = []
var tracers: Array = []

var ai: CharacterBody3D
var ai_visual: Node3D
var ai_hp := 100
var ai_yaw := PI / 2.0
var ai_ammo := 30
var ai_reload_timer := 0.0
var ai_fire_cooldown := 0.0
var ai_reaction_timer := 0.0
var ai_burst_left := 0
var ai_waypoint := ARENA_AI_POS
var ai_waypoint_timer := 0.0
var ai_strafe_dir := 1.0
var ai_strafe_timer := 0.0
var ai_alert_timer := 0.0
var rng := RandomNumberGenerator.new()

var sun: DirectionalLight3D
var scale_modes := [0.6, 0.75, 1.0]
var scale_index := 1
var hud_label: Label
var score_label: Label
var message_label: Label
var panel_label: Label
var fps_timer := 0.0
var net_config: Dictionary

# ---------- AI 公平規則（可被 self-test 驗證） ----------
static func angle_diff(a: float, b: float) -> float:
	return absf(wrapf(a - b, -PI, PI))

static func turn_toward(current: float, target: float, max_step: float) -> float:
	var diff := wrapf(target - current, -PI, PI)
	return current + clampf(diff, -max_step, max_step)

static func ai_can_fire(facing_yaw: float, target_yaw: float, has_los: bool, reaction_ready: bool, ammo_left: int, reloading_now: bool) -> bool:
	# 不能直接往後射、不能瞬間 180 鎖定：必須先轉到面向目標（誤差 < 約 6 度）、
	# 有視線、反應時間到、有子彈且不在裝彈，才能開火。跟玩家同一套規則。
	if not has_los or not reaction_ready or ammo_left <= 0 or reloading_now:
		return false
	return angle_diff(facing_yaw, target_yaw) < 0.10

## 官方手機自瞄：只輕微吸附，轉向速度有上限，不能瞬鎖。
static func aim_assist_step(current_yaw: float, current_pitch: float, target_yaw: float, target_pitch: float, delta: float) -> Vector2:
	var max_step := 1.1 * delta # rad/s 上限
	var dy := clampf(wrapf(target_yaw - current_yaw, -PI, PI), -max_step, max_step)
	var dp := clampf(target_pitch - current_pitch, -max_step * 0.7, max_step * 0.7)
	return Vector2(current_yaw + dy * 0.55, current_pitch + dp * 0.55)

static func auto_shoot_ready(touch: bool, enabled: bool, on_target: bool, held_time: float) -> bool:
	# 只有手機觸控、玩家自己開、準心在看得見的目標上並停留反應時間才開火。
	return touch and enabled and on_target and held_time >= 0.25

func _ready() -> void:
	rng.randomize()
	touch_mode = OS.has_feature("mobile") or OS.has_feature("ios") or "--touch-test" in OS.get_cmdline_user_args()
	net_config = NetConfigScript.load_config()
	_build_environment()
	_build_lobby()
	_build_training()
	_build_arena()
	_build_player()
	_build_ai()
	_build_npcs()
	_build_hud()
	if touch_mode:
		_build_touch_controls()
	apply_scale_mode()
	if touch_mode:
		show_message("歡迎來到水豚槍戰：左搖桿移動、右側拖曳瞄準、按互動開始")
	else:
		show_message("歡迎來到水豚槍戰主大廳：WASD 移動、滑鼠瞄準、E 互動、踩決鬥墊按 E 開始 1v1")
	if "--self-test" in OS.get_cmdline_user_args():
		_run_self_test()
	elif not touch_mode:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _run_self_test() -> void:
	var ok := true
	# 背對玩家（差 180 度）絕對不能開火
	ok = ok and not ai_can_fire(0.0, PI, true, true, 30, false)
	# 面向玩家、有視線、反應完成才可以
	ok = ok and ai_can_fire(0.0, 0.05, true, true, 30, false)
	# 隔牆（無視線）不能開火
	ok = ok and not ai_can_fire(0.0, 0.0, false, true, 30, false)
	# 裝彈中 / 沒子彈不能開火
	ok = ok and not ai_can_fire(0.0, 0.0, true, true, 30, true)
	ok = ok and not ai_can_fire(0.0, 0.0, true, true, 0, false)
	# 轉身速度受限：一步最多轉 max_step，不能瞬間 180
	var stepped := turn_toward(0.0, PI, 0.04)
	ok = ok and absf(stepped) <= 0.0401
	# 手機自瞄只能輕微吸附，不能瞬間轉 180 度
	var assisted := aim_assist_step(0.0, 0.0, PI, 1.0, 1.0 / 60.0)
	ok = ok and absf(assisted.x) < 0.02 and absf(assisted.y) < 0.02
	# 自動射擊只有手機觸控 + 開啟 + 反應時間到才觸發，電腦版永遠不行
	ok = ok and auto_shoot_ready(true, true, true, 0.30)
	ok = ok and not auto_shoot_ready(false, true, true, 1.0)
	ok = ok and not auto_shoot_ready(true, true, true, 0.10)
	ok = ok and not auto_shoot_ready(true, false, true, 1.0)
	# 場景物件存在
	ok = ok and player != null and ai != null and targets.size() >= 5 and interact_points.size() >= 6
	print("SELF-TEST ", "PASS" if ok else "FAIL",
		" targets=", targets.size(), " interact=", interact_points.size(),
		" renderer=gl_compatibility net_connected=", net_config.get("connected", false))
	get_tree().quit(0 if ok else 1)

# ---------- 材質 / 建模 helpers ----------
func mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	return m

func box(parent: Node, pos: Vector3, size: Vector3, color: Color, collision := true, rot_y := 0.0) -> Node3D:
	var body: Node3D
	if collision:
		body = StaticBody3D.new()
	else:
		body = Node3D.new()
	body.position = pos
	body.rotation.y = rot_y
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = mat(color)
	mesh.mesh = bm
	body.add_child(mesh)
	if collision:
		var shape := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		shape.shape = bs
		body.add_child(shape)
	parent.add_child(body)
	return body

func cylinder(parent: Node, pos: Vector3, radius: float, height: float, color: Color, collision := false) -> Node3D:
	var body: Node3D
	if collision:
		body = StaticBody3D.new()
	else:
		body = Node3D.new()
	body.position = pos
	var mesh := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 20
	cm.material = mat(color)
	mesh.mesh = cm
	body.add_child(mesh)
	if collision:
		var shape := CollisionShape3D.new()
		var cs := CylinderShape3D.new()
		cs.radius = radius
		cs.height = height
		shape.shape = cs
		body.add_child(shape)
	parent.add_child(body)
	return body

func sphere(parent: Node, pos: Vector3, radius: float, color: Color, scale_v := Vector3.ONE) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	sm.radial_segments = 14
	sm.rings = 8
	sm.material = mat(color)
	mesh.mesh = sm
	mesh.position = pos
	mesh.scale = scale_v
	parent.add_child(mesh)
	return mesh

func sign_label(text: String, pos: Vector3, color: Color, rot_y := 0.0, font_size := 96) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font_size = font_size
	l.modulate = color
	l.outline_size = 12
	l.outline_modulate = Color(0.08, 0.08, 0.08)
	l.position = pos
	l.rotation.y = rot_y
	l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	add_child(l)
	return l

## 跟網頁版一樣比例的水豚：棕色圓身體、方鼻子、小耳朵、隊服、拿槍的手臂。
## 面向 -Z。shirt = 隊服顏色（紅隊 / 藍隊 / NPC 各色）。
func build_capybara(parent: Node, pos: Vector3, shirt: Color, with_gun := true) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	parent.add_child(root)
	var fur := Color(0.62, 0.42, 0.23)
	var fur_light := Color(0.78, 0.57, 0.34)
	var dark := Color(0.16, 0.10, 0.06)
	# 腿 + 鞋
	for sx in [-0.18, 0.18]:
		box(root, Vector3(sx, 0.28, 0), Vector3(0.24, 0.56, 0.28), Color(0.25, 0.28, 0.38), false)
		box(root, Vector3(sx, 0.05, -0.06), Vector3(0.28, 0.1, 0.42), Color(0.95, 0.95, 0.95), false)
	# 身體（隊服）+ 肚子
	sphere(root, Vector3(0, 0.95, 0), 0.52, shirt, Vector3(0.92, 1.05, 0.82))
	sphere(root, Vector3(0, 0.88, -0.30), 0.36, fur_light, Vector3(0.85, 1.0, 0.55))
	# 手臂（向前拿槍）
	for sx in [-0.52, 0.52]:
		var arm := box(root, Vector3(sx, 1.05, -0.28), Vector3(0.2, 0.2, 0.72), fur, false)
		arm.rotation.x = -0.25
		sphere(root, Vector3(sx * 0.72, 1.12, -0.62), 0.13, fur_light)
	# 頭：圓臉 + 方鼻子 + 耳朵 + 眼睛
	sphere(root, Vector3(0, 1.72, -0.05), 0.44, fur, Vector3(0.95, 0.9, 0.95))
	box(root, Vector3(0, 1.58, -0.46), Vector3(0.52, 0.36, 0.34), fur_light, false)
	sphere(root, Vector3(0, 1.66, -0.64), 0.09, dark, Vector3(1.4, 0.7, 0.6))
	for sx in [-0.30, 0.30]:
		sphere(root, Vector3(sx, 2.08, 0.02), 0.13, Color(0.45, 0.29, 0.15))
		sphere(root, Vector3(sx * 0.72, 1.82, -0.42), 0.055, dark)
	if with_gun:
		build_gun_model(root, Vector3(0.18, 1.18, -0.78), 0)
	return root

## 武器外觀跟網頁版同風格：深灰槍身、木色護木、彈匣、瞄具。面向 -Z。
func build_gun_model(parent: Node, pos: Vector3, kind: int) -> Node3D:
	var gun := Node3D.new()
	gun.position = pos
	parent.add_child(gun)
	var dark := Color(0.16, 0.17, 0.20)
	var wood := Color(0.55, 0.36, 0.20)
	if kind == 0: # 突擊步槍
		box(gun, Vector3(0, 0, -0.18), Vector3(0.09, 0.13, 0.78), dark, false)
		box(gun, Vector3(0, -0.02, -0.52), Vector3(0.08, 0.10, 0.30), wood, false)
		box(gun, Vector3(0, -0.16, -0.12), Vector3(0.07, 0.24, 0.11), dark, false)
		box(gun, Vector3(0, 0.11, -0.25), Vector3(0.05, 0.09, 0.16), dark, false)
		box(gun, Vector3(0, -0.03, 0.28), Vector3(0.08, 0.12, 0.24), wood, false)
	elif kind == 1: # 手槍
		box(gun, Vector3(0, 0.02, -0.12), Vector3(0.07, 0.10, 0.34), dark, false)
		var grip := box(gun, Vector3(0, -0.13, 0.02), Vector3(0.07, 0.24, 0.10), wood, false)
		grip.rotation.x = 0.3
	else: # 近戰球棒
		var bat := cylinder(gun, Vector3(0, 0.05, -0.30), 0.055, 0.85, wood, false)
		bat.rotation.x = PI / 2.0 - 0.35
	return gun

func _build_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.45, 0.75, 0.95)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.85, 0.9, 1.0)
	env.ambient_light_energy = 0.9
	env.fog_enabled = false
	we.environment = env
	add_child(we)
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -30, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = false # 效能模式預設關陰影，F3 可開低陰影
	add_child(sun)

func perimeter(center: Vector3, half_x: float, half_z: float, color: Color, height := 3.2) -> void:
	box(self, center + Vector3(0, height / 2, -half_z), Vector3(half_x * 2 + 1, height, 1), color)
	box(self, center + Vector3(0, height / 2, half_z), Vector3(half_x * 2 + 1, height, 1), color)
	box(self, center + Vector3(-half_x, height / 2, 0), Vector3(1, height, half_z * 2 + 1), color)
	box(self, center + Vector3(half_x, height / 2, 0), Vector3(1, height, half_z * 2 + 1), color)

func add_interact(name: String, pos: Vector3, action: String, hint: String) -> void:
	interact_points.append({"name": name, "pos": pos, "action": action, "hint": hint})

func _build_lobby() -> void:
	# 跟網頁版主大廳同配色：沙色地板、綠色中央地毯、彩色建築、紅藍決鬥墊
	box(self, Vector3(0, -0.5, 0), Vector3(48, 1, 38), Color(0.85, 0.76, 0.58))
	box(self, Vector3(0, 0.03, 0), Vector3(14, 0.06, 30), Color(0.25, 0.72, 0.42), false)
	box(self, Vector3(0, 0.04, -12), Vector3(30, 0.06, 7), Color(0.35, 0.62, 0.85), false)
	perimeter(Vector3.ZERO, 23, 18, Color(0.55, 0.65, 0.75))
	# 北邊決鬥墊（紅 / 藍）
	for i in range(5):
		var x := -12.0 + i * 6.0
		cylinder(self, Vector3(x, 0.12, -12), 1.7, 0.24, Color(0.88, 0.25, 0.25) if i % 2 == 0 else Color(0.25, 0.45, 0.92))
		sign_label("1v1" if i == 2 else "%dv%d" % [i + 1, i + 1], Vector3(x, 2.6, -14.5), Color.WHITE, 0, 80)
	sign_label("決鬥墊 · 按 E 開始 1v1 AI", Vector3(0, 4.6, -16.5), Color(1, 0.9, 0.4), 0, 110)
	add_interact("決鬥墊", Vector3(0, 1, -12), "arena", "按 E 開始 1v1 AI 對戰")
	# 中央訓練場入口
	box(self, Vector3(0, 1.6, 2), Vector3(7, 3.2, 0.6), Color(0.95, 0.55, 0.2))
	sign_label("訓練場", Vector3(0, 3.9, 1.5), Color.WHITE, 0, 120)
	sign_label("按 E 進入", Vector3(0, 0.8, 1.5), Color.WHITE, 0, 64)
	add_interact("訓練場入口", Vector3(0, 1, 4.5), "training", "按 E 進入訓練場")
	# 西邊武器庫、東邊排行榜、南邊帳號/私人伺服器（展示 + 互動提示）
	_station(Vector3(-18, 0, -4), PI / 2, Color(0.45, 0.35, 0.75), "武器庫", "武器庫：突擊步槍 / 手槍 / 近戰球棒（1/2/3 切換）。更多槍與鑰匙解鎖在網頁版，未來共用帳號連動。")
	_station(Vector3(18, 0, -4), -PI / 2, Color(0.2, 0.65, 0.6), "排行榜", "排行榜：原型先顯示本機戰績。未來與網頁版共用 Go 伺服器排行榜。")
	_station(Vector3(-10, 0, 15), PI, Color(0.85, 0.45, 0.65), "帳號中心", "帳號中心：原型尚未連線。未來登入後與網頁版共用鑰匙、解鎖與等級。")
	_station(Vector3(10, 0, 15), PI, Color(0.35, 0.5, 0.9), "私人伺服器", "私人伺服器：未來用房間碼邀朋友，網頁版與 Godot 版可同房。原型先打 AI。")
	# 彩色建築 + 橘色屋頂（網頁版大廳風格）
	var house_colors := [Color(0.95, 0.75, 0.55), Color(0.65, 0.85, 0.95), Color(0.95, 0.65, 0.65), Color(0.75, 0.9, 0.7)]
	for i in range(8):
		var x := -21.0 + i * 6.0
		var c: Color = house_colors[i % house_colors.size()]
		box(self, Vector3(x, 2.5, -20.5), Vector3(5, 5, 3), c, false)
		var roof := box(self, Vector3(x, 5.6, -20.5), Vector3(5.6, 0.5, 3.6), Color(0.9, 0.45, 0.2), false)
		roof.rotation.z = 0.0
		box(self, Vector3(x, 3.2, -18.9), Vector3(1.2, 1.4, 0.1), Color(0.25, 0.4, 0.6), false)
	# 溫泉池裝飾 + 橘子樹
	cylinder(self, Vector3(-16, 0.15, 9), 3.2, 0.3, Color(0.35, 0.85, 0.85))
	cylinder(self, Vector3(16, 0.15, 9), 3.2, 0.3, Color(0.35, 0.85, 0.85))
	for p in [Vector3(-20, 0, 12), Vector3(20, 0, 12), Vector3(-20, 0, -14), Vector3(20, 0, -14)]:
		cylinder(self, p + Vector3(0, 1.2, 0), 0.28, 2.4, Color(0.45, 0.3, 0.18), true)
		sphere(self, p + Vector3(0, 3.2, 0), 1.5, Color(0.3, 0.7, 0.35))
		for j in range(5):
			sphere(self, p + Vector3(rng.randf_range(-1.2, 1.2), rng.randf_range(2.4, 3.8), rng.randf_range(-1.2, 1.2)), 0.18, Color(1, 0.55, 0.1))

func _station(pos: Vector3, rot_y: float, color: Color, title: String, panel_text: String) -> void:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rot_y
	add_child(root)
	box(root, Vector3(0, 1.5, 0), Vector3(6, 3, 0.8), color)
	box(root, Vector3(0, 3.4, 0), Vector3(6.6, 0.5, 1.4), Color(0.9, 0.45, 0.2), false)
	box(root, Vector3(0, 0.55, -1.0), Vector3(5, 1.1, 1.0), Color(0.6, 0.45, 0.3))
	var l := Label3D.new()
	l.text = title
	l.font_size = 120
	l.modulate = Color.WHITE
	l.outline_size = 12
	l.outline_modulate = Color(0.08, 0.08, 0.08)
	l.position = Vector3(0, 2.4, -0.6)
	l.rotation.y = PI
	root.add_child(l)
	var front := pos + Vector3(sin(rot_y), 0, cos(rot_y)) * -2.6 + Vector3(0, 1, 0)
	add_interact(title, front, "panel:" + panel_text, "按 E 查看" + title)

func _build_training() -> void:
	var c := Vector3(-70, 0, 0)
	box(self, c + Vector3(0, -0.5, 0), Vector3(36, 1, 36), Color(0.7, 0.78, 0.62))
	box(self, c + Vector3(0, 0.03, 4), Vector3(8, 0.06, 24), Color(0.85, 0.7, 0.45), false)
	perimeter(c, 17, 17, Color(0.5, 0.62, 0.5))
	sign_label("訓練場 · 打靶子得分 · L 回大廳", c + Vector3(0, 4.5, -15), Color.WHITE, 0, 100)
	add_interact("回大廳", c + Vector3(0, 1, 15), "lobby", "按 E 回主大廳")
	# 水豚靶子（跟網頁版訓練場同風格）
	var spots := [Vector3(-10, 0, -12), Vector3(-5, 0, -8), Vector3(0, 0, -13), Vector3(5, 0, -8), Vector3(10, 0, -12), Vector3(-7, 0, -2), Vector3(7, 0, -2)]
	for s in spots:
		var body := StaticBody3D.new()
		body.position = c + s
		body.set_meta("kind", "target")
		body.set_meta("hp", 50)
		body.set_meta("home", c + s)
		add_child(body)
		var shape := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.55
		cap.height = 2.1
		shape.shape = cap
		shape.position.y = 1.05
		body.add_child(shape)
		build_capybara(body, Vector3.ZERO, Color(0.95, 0.75, 0.25), false)
		var ring := cylinder(body, Vector3(0, 1.45, -0.62), 0.34, 0.06, Color(0.9, 0.2, 0.2))
		ring.rotation.x = PI / 2
		var ring2 := cylinder(body, Vector3(0, 1.45, -0.66), 0.18, 0.06, Color.WHITE)
		ring2.rotation.x = PI / 2
		targets.append(body)
	for x in [-12.0, 12.0]:
		box(self, c + Vector3(x, 1, -5), Vector3(2, 2, 2), Color(0.65, 0.5, 0.35))

func _build_arena() -> void:
	var c := Vector3(70, 0, 0)
	# 溫泉競技場：木平台、青色溫泉池、橘屋頂小屋、木箱掩體（比照網頁版地圖）
	box(self, c + Vector3(0, -0.5, 0), Vector3(44, 1, 34), Color(0.72, 0.58, 0.42))
	perimeter(c, 21, 16, Color(0.55, 0.45, 0.35), 4.0)
	sign_label("溫泉競技場 · 1v1 先拿 5 回合 · L 回大廳", c + Vector3(0, 5.2, -14.5), Color(1, 0.9, 0.4), 0, 100)
	for p in [Vector3(-8, 0, -8), Vector3(8, 0, 8), Vector3(0, 0, 0)]:
		cylinder(self, c + p + Vector3(0, 0.18, 0), 3.4, 0.36, Color(0.35, 0.85, 0.85), true)
		cylinder(self, c + p + Vector3(0, 0.42, 0), 2.7, 0.12, Color(0.55, 0.95, 0.95), false)
	var crates := [Vector3(-14, 0, -6), Vector3(-14, 0, 6), Vector3(14, 0, -6), Vector3(14, 0, 6),
		Vector3(-6, 0, 0), Vector3(6, 0, 0), Vector3(0, 0, -11), Vector3(0, 0, 11),
		Vector3(-10, 0, 11), Vector3(10, 0, -11)]
	for p in crates:
		box(self, c + p + Vector3(0, 1, 0), Vector3(2.2, 2, 2.2), Color(0.68, 0.52, 0.34))
		box(self, c + p + Vector3(0, 2.05, 0), Vector3(2.3, 0.12, 2.3), Color(0.55, 0.4, 0.26), false)
	for p in [Vector3(-18, 0, -13), Vector3(18, 0, 13)]:
		box(self, c + p + Vector3(0, 2, 0), Vector3(6, 4, 5), Color(0.92, 0.8, 0.62))
		box(self, c + p + Vector3(0, 4.4, 0), Vector3(6.8, 0.6, 5.8), Color(0.9, 0.45, 0.2), false)
	# 紅藍出生墊
	cylinder(self, ARENA_PLAYER_POS + Vector3(0, -1.0, 0), 1.8, 0.24, Color(0.25, 0.45, 0.92))
	cylinder(self, ARENA_AI_POS + Vector3(0, -1.0, 0), 1.8, 0.24, Color(0.88, 0.25, 0.25))
	add_interact("回大廳", c + Vector3(-19, 1, 14), "lobby", "按 E 回主大廳")

func _build_player() -> void:
	player = CharacterBody3D.new()
	player.position = LOBBY_POS
	player.set_meta("kind", "player")
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.42
	cap.height = 1.8
	shape.shape = cap
	shape.position.y = 0.9
	player.add_child(shape)
	camera = Camera3D.new()
	camera.position = Vector3(0, 1.62, 0)
	camera.fov = 75
	camera.far = 220
	player.add_child(camera)
	add_child(player)
	_refresh_viewmodel()

func _refresh_viewmodel() -> void:
	if viewmodel:
		viewmodel.queue_free()
	viewmodel = Node3D.new()
	viewmodel.position = Vector3(0.34, -0.32, -0.62)
	viewmodel.rotation.y = 0.06
	camera.add_child(viewmodel)
	# 水豚手臂 + 武器（跟網頁版第一人稱同風格）
	var arm := box(viewmodel, Vector3(-0.05, -0.10, 0.18), Vector3(0.16, 0.16, 0.55), Color(0.62, 0.42, 0.23), false)
	arm.rotation.x = 0.35
	sphere(viewmodel, Vector3(0, -0.04, -0.08), 0.11, Color(0.78, 0.57, 0.34))
	build_gun_model(viewmodel, Vector3.ZERO, weapon_index)

func _build_ai() -> void:
	ai = CharacterBody3D.new()
	ai.position = ARENA_AI_POS
	ai.set_meta("kind", "ai")
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.48
	cap.height = 2.0
	shape.shape = cap
	shape.position.y = 1.0
	ai.add_child(shape)
	ai_visual = build_capybara(ai, Vector3.ZERO, Color(0.88, 0.25, 0.25), true)
	add_child(ai)

func _build_npcs() -> void:
	var shirts := [Color(0.3, 0.7, 0.9), Color(0.95, 0.6, 0.25), Color(0.5, 0.85, 0.45), Color(0.85, 0.45, 0.75)]
	var spots := [Vector3(-8, 0, 8), Vector3(7, 0, 6), Vector3(-14, 0, -10), Vector3(13, 0, -9)]
	for i in range(spots.size()):
		var npc := build_capybara(self, spots[i], shirts[i], false)
		npcs.append({"node": npc, "home": spots[i], "phase": rng.randf_range(0, TAU), "speed": rng.randf_range(0.5, 0.9)})

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud_label = _hud_text(layer, Vector2(16, 12), 22, HORIZONTAL_ALIGNMENT_LEFT)
	score_label = _hud_text(layer, Vector2(-356, 12), 22, HORIZONTAL_ALIGNMENT_RIGHT)
	score_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	score_label.size = Vector2(340, 90)
	var cross := _hud_text(layer, Vector2(-20, -24), 36, HORIZONTAL_ALIGNMENT_CENTER)
	cross.set_anchors_preset(Control.PRESET_CENTER)
	cross.size = Vector2(40, 48)
	cross.text = "+"
	message_label = _hud_text(layer, Vector2(-450, -92), 24, HORIZONTAL_ALIGNMENT_CENTER)
	message_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	message_label.size = Vector2(900, 40)
	panel_label = _hud_text(layer, Vector2(-420, -190), 24, HORIZONTAL_ALIGNMENT_CENTER)
	panel_label.set_anchors_preset(Control.PRESET_CENTER)
	panel_label.size = Vector2(840, 120)
	panel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var help := _hud_text(layer, Vector2(16, -64), 18, HORIZONTAL_ALIGNMENT_LEFT)
	help.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	help.size = Vector2(900, 52)
	help.text = "" if touch_mode else "WASD 移動 · 滑鼠瞄準 · 左鍵射擊 · Space 跳 · Shift 快跑 · 1/2/3 換槍 · R 裝彈 · E 互動 · L 回大廳 · F2 解析度 · F3 陰影 · Esc 放開滑鼠"

func _hud_text(parent: Node, pos: Vector2, font_size: int, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.position = pos
	l.size = Vector2(520, 110)
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("shadow_offset_x", 2)
	l.add_theme_constant_override("shadow_offset_y", 2)
	parent.add_child(l)
	return l

func _touch_button(parent: Node, text: String, anchor: int, offset: Vector2, size: Vector2) -> Button:
	var b := Button.new()
	b.text = text
	b.set_anchors_preset(anchor)
	b.position = offset
	b.size = size
	b.add_theme_font_size_override("font_size", 24)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.12, 0.18, 0.55)
	style.corner_radius_top_left = 36
	style.corner_radius_top_right = 36
	style.corner_radius_bottom_left = 36
	style.corner_radius_bottom_right = 36
	style.border_color = Color(1, 1, 1, 0.65)
	style.set_border_width_all(2)
	b.add_theme_stylebox_override("normal", style)
	b.add_theme_stylebox_override("hover", style)
	b.add_theme_stylebox_override("pressed", style)
	parent.add_child(b)
	return b

func _build_touch_controls() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	# 左搖桿（動態原點，視覺跟著手指）
	joy_base = Panel.new()
	joy_base.size = Vector2(170, 170)
	joy_base.visible = false
	var base_style := StyleBoxFlat.new()
	base_style.bg_color = Color(1, 1, 1, 0.14)
	base_style.set_corner_radius_all(85)
	base_style.border_color = Color(1, 1, 1, 0.5)
	base_style.set_border_width_all(2)
	joy_base.add_theme_stylebox_override("panel", base_style)
	layer.add_child(joy_base)
	joy_knob = Panel.new()
	joy_knob.size = Vector2(74, 74)
	joy_knob.visible = false
	var knob_style := StyleBoxFlat.new()
	knob_style.bg_color = Color(1, 1, 1, 0.45)
	knob_style.set_corner_radius_all(37)
	joy_knob.add_theme_stylebox_override("panel", knob_style)
	layer.add_child(joy_knob)
	var hint := Label.new()
	hint.text = "左搖桿移動 · 右側拖曳瞄準"
	hint.position = Vector2(24, -44)
	hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hint.add_theme_font_size_override("font_size", 20)
	layer.add_child(hint)
	# 右側按鈕
	var fire := _touch_button(layer, "開火", Control.PRESET_BOTTOM_RIGHT, Vector2(-190, -210), Vector2(150, 150))
	fire.button_down.connect(func() -> void:
		touch_fire_held = true
		try_shoot())
	fire.button_up.connect(func() -> void: touch_fire_held = false)
	var jump := _touch_button(layer, "跳", Control.PRESET_BOTTOM_RIGHT, Vector2(-330, -150), Vector2(105, 105))
	jump.button_down.connect(func() -> void: touch_jump_held = true)
	jump.button_up.connect(func() -> void: touch_jump_held = false)
	var reload_b := _touch_button(layer, "裝彈", Control.PRESET_BOTTOM_RIGHT, Vector2(-190, -330), Vector2(105, 80))
	reload_b.pressed.connect(start_reload)
	var weapon_b := _touch_button(layer, "換武器", Control.PRESET_BOTTOM_RIGHT, Vector2(-330, -270), Vector2(120, 80))
	weapon_b.pressed.connect(func() -> void: switch_weapon((weapon_index + 1) % WEAPONS.size()))
	var interact_b := _touch_button(layer, "互動", Control.PRESET_CENTER_RIGHT, Vector2(-150, -45), Vector2(120, 90))
	interact_b.pressed.connect(try_interact)
	var lobby_b := _touch_button(layer, "回大廳", Control.PRESET_TOP_LEFT, Vector2(16, 118), Vector2(110, 58))
	lobby_b.pressed.connect(func() -> void:
		teleport(LOBBY_POS, "lobby", 0)
		show_message("回到主大廳"))
	aim_assist_button = _touch_button(layer, "自瞄：開", Control.PRESET_TOP_RIGHT, Vector2(-300, 118), Vector2(132, 58))
	aim_assist_button.pressed.connect(func() -> void:
		aim_assist_enabled = not aim_assist_enabled
		aim_assist_button.text = "自瞄：" + ("開" if aim_assist_enabled else "關"))
	auto_shoot_button = _touch_button(layer, "自動射擊：關", Control.PRESET_TOP_RIGHT, Vector2(-160, 118), Vector2(150, 58))
	auto_shoot_button.pressed.connect(func() -> void:
		auto_shoot_enabled = not auto_shoot_enabled
		auto_shoot_timer = 0.0
		auto_shoot_button.text = "自動射擊：" + ("開" if auto_shoot_enabled else "關"))

func show_message(text: String) -> void:
	if message_label:
		message_label.text = text
	message_timer = 4.5

func apply_scale_mode() -> void:
	var vp := get_viewport()
	if vp:
		vp.scaling_3d_scale = scale_modes[scale_index]

func teleport(pos: Vector3, new_mode: String, face_yaw: float) -> void:
	player.global_position = pos
	player.velocity = Vector3.ZERO
	velocity_y = 0
	yaw = face_yaw
	pitch = 0
	mode = new_mode
	panel_label.text = ""

func _unhandled_input(event: InputEvent) -> void:
	if touch_mode and event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		var vp_size := get_viewport().get_visible_rect().size
		if st.pressed:
			if st.position.x < vp_size.x * 0.45 and joy_touch_id == -1:
				joy_touch_id = st.index
				joy_origin = st.position
				joy_vector = Vector2.ZERO
				joy_base.position = joy_origin - Vector2(85, 85)
				joy_knob.position = joy_origin - Vector2(37, 37)
				joy_base.visible = true
				joy_knob.visible = true
			elif aim_touch_id == -1:
				aim_touch_id = st.index
		else:
			if st.index == joy_touch_id:
				joy_touch_id = -1
				joy_vector = Vector2.ZERO
				joy_base.visible = false
				joy_knob.visible = false
			if st.index == aim_touch_id:
				aim_touch_id = -1
	elif touch_mode and event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index == joy_touch_id:
			var offset := sd.position - joy_origin
			if offset.length() > 72.0:
				offset = offset.normalized() * 72.0
			joy_vector = offset / 72.0
			joy_knob.position = joy_origin + offset - Vector2(37, 37)
		elif sd.index == aim_touch_id:
			# 自瞄吸附區內拖曳減速，方便停在目標身上
			var sens := 0.0032
			if aim_assist_enabled and _aim_assist_candidate() != null:
				sens *= 0.55
			yaw -= sd.relative.x * sens
			pitch = clampf(pitch - sd.relative.y * sens, -1.35, 1.35)
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		yaw -= mm.relative.x * 0.0022
		pitch = clampf(pitch - mm.relative.y * 0.0022, -1.35, 1.35)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and mb.pressed:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			else:
				mouse_held = mb.pressed
				if mb.pressed:
					try_shoot()
	elif event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).keycode:
			KEY_1: switch_weapon(0)
			KEY_2: switch_weapon(1)
			KEY_3: switch_weapon(2)
			KEY_R: start_reload()
			KEY_E: try_interact()
			KEY_L:
				teleport(LOBBY_POS, "lobby", 0)
				show_message("回到主大廳")
			KEY_F2:
				scale_index = (scale_index + 1) % scale_modes.size()
				apply_scale_mode()
				show_message("解析度縮放：%d%%（效能模式）" % int(scale_modes[scale_index] * 100))
			KEY_F3:
				sun.shadow_enabled = not sun.shadow_enabled
				show_message("陰影：" + ("開（低）" if sun.shadow_enabled else "關（效能）"))
			KEY_ESCAPE:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func switch_weapon(i: int) -> void:
	if i == weapon_index:
		return
	weapon_index = i
	reloading = false
	_refresh_viewmodel()
	show_message("切換：" + str(WEAPONS[i]["name"]))

func start_reload() -> void:
	var w: Dictionary = WEAPONS[weapon_index]
	if reloading or int(w["mag"]) > 100 or ammo[weapon_index] >= int(w["mag"]):
		return
	reloading = true
	show_message("裝彈中…")
	await get_tree().create_timer(float(w["reload"])).timeout
	ammo[weapon_index] = int(w["mag"])
	reloading = false

func try_interact() -> void:
	var best: Dictionary = {}
	var best_dist := 4.2
	for p in interact_points:
		var d: float = player.global_position.distance_to(p["pos"])
		if d < best_dist:
			best_dist = d
			best = p
	if best.is_empty():
		return
	var action := str(best["action"])
	if action == "arena":
		player_hp = 100
		player_score = 0
		ai_score = 0
		reset_ai()
		teleport(ARENA_PLAYER_POS, "arena", -PI / 2)
		show_message("1v1 開始！先拿 5 回合 · AI 會移動、轉身、裝彈，不會往後射")
	elif action == "training":
		teleport(TRAINING_POS, "training", 0)
		show_message("訓練場：射擊水豚靶子得分，1/2/3 換槍試手感")
	elif action == "lobby":
		teleport(LOBBY_POS, "lobby", 0)
		show_message("回到主大廳")
	elif action.begins_with("panel:"):
		panel_label.text = action.substr(6)
		message_timer = 6.0

func _physics_process(delta: float) -> void:
	_update_player(delta)
	if mode == "arena":
		_update_ai(delta)
	_update_npcs(delta)

func _update_player(delta: float) -> void:
	player.rotation.y = yaw
	camera.rotation.x = pitch
	var input_dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_A): input_dir.x -= 1
	if Input.is_key_pressed(KEY_D): input_dir.x += 1
	if Input.is_key_pressed(KEY_W): input_dir.y -= 1
	if Input.is_key_pressed(KEY_S): input_dir.y += 1
	if touch_mode:
		input_dir += joy_vector
		input_dir = input_dir.limit_length(1.0)
	var speed := 7.2 if Input.is_key_pressed(KEY_SHIFT) or (touch_mode and joy_vector.length() > 0.92) else 5.2
	var dir := (Basis(Vector3.UP, yaw) * Vector3(input_dir.x, 0, input_dir.y))
	if dir.length() > 1.0:
		dir = dir.normalized()
	if player.is_on_floor():
		velocity_y = -0.5
		if Input.is_key_pressed(KEY_SPACE) or (touch_mode and touch_jump_held):
			velocity_y = 6.4
	else:
		velocity_y -= 16.0 * delta
	player.velocity = Vector3(dir.x * speed, velocity_y, dir.z * speed)
	player.move_and_slide()
	if player.global_position.y < -5:
		teleport(LOBBY_POS, "lobby", 0)

## 找準心附近、看得見（不隔牆）的敵人身體中心；沒有就回傳 null。
## 只給手機觸控自瞄用，瞄身體不鎖頭。
func _aim_assist_candidate() -> Variant:
	if not touch_mode or camera == null:
		return null
	var from := camera.global_position
	var forward := -camera.global_transform.basis.z
	var candidates: Array = []
	if mode == "arena" and ai != null:
		candidates.append(ai.global_position + Vector3(0, 1.1, 0))
	if mode == "training":
		for t in targets:
			candidates.append((t as Node3D).global_position + Vector3(0, 1.1, 0))
	var best: Variant = null
	var best_angle := 0.14 # 約 8 度內才吸附
	for point in candidates:
		var to_point: Vector3 = point - from
		var dist := to_point.length()
		if dist < 1.5 or dist > 60.0:
			continue
		var angle := forward.angle_to(to_point.normalized())
		if angle >= best_angle:
			continue
		# 視線檢查：中間有牆就不吸附（不隔牆）
		var hit := raycast(from, point, [player.get_rid()])
		if not hit.is_empty() and (hit["position"] as Vector3).distance_to(point) > 0.9:
			continue
		best_angle = angle
		best = point
	return best

func _update_touch_aim(delta: float) -> void:
	if not touch_mode:
		return
	if aim_assist_enabled:
		var candidate: Variant = _aim_assist_candidate()
		if candidate != null:
			var point: Vector3 = candidate
			var to_point := point - camera.global_position
			var target_yaw := atan2(-to_point.x, -to_point.z)
			var horizontal := Vector2(to_point.x, to_point.z).length()
			var target_pitch := atan2(to_point.y, horizontal)
			var stepped := aim_assist_step(yaw, pitch, target_yaw, target_pitch, delta)
			yaw = stepped.x
			pitch = clampf(stepped.y, -1.35, 1.35)
	# 自動射擊：準心真的壓在看得見的目標上，停留反應時間才開火
	var on_target := false
	if auto_shoot_enabled:
		var from := camera.global_position
		var dir := -camera.global_transform.basis.z
		var hit := raycast(from, from + dir * float(WEAPONS[weapon_index]["range"]), [player.get_rid()])
		if not hit.is_empty():
			var collider: Object = hit["collider"]
			on_target = collider.has_meta("kind") and str(collider.get_meta("kind")) in ["ai", "target"]
	auto_shoot_timer = auto_shoot_timer + delta if on_target else 0.0
	if auto_shoot_ready(touch_mode, auto_shoot_enabled, on_target, auto_shoot_timer):
		try_shoot()

func _process(delta: float) -> void:
	shoot_cooldown = maxf(0, shoot_cooldown - delta)
	_update_touch_aim(delta)
	if (mouse_held or (touch_mode and touch_fire_held)) and bool(WEAPONS[weapon_index]["auto"]):
		try_shoot()
	message_timer -= delta
	if message_timer <= 0 and message_label:
		message_label.text = ""
		panel_label.text = ""
	# 曳光彈淡出
	for i in range(tracers.size() - 1, -1, -1):
		tracers[i]["life"] -= delta
		if tracers[i]["life"] <= 0:
			(tracers[i]["node"] as Node).queue_free()
			tracers.remove_at(i)
	fps_timer -= delta
	if fps_timer <= 0:
		fps_timer = 0.25
		_update_hud()

func _update_hud() -> void:
	var w: Dictionary = WEAPONS[weapon_index]
	var ammo_text := "∞" if weapon_index == 2 else "%d / %d" % [ammo[weapon_index], int(w["mag"])]
	hud_label.text = "FPS %d · OpenGL · 縮放 %d%%\nHP %d · %s · %s%s" % [
		Engine.get_frames_per_second(), int(scale_modes[scale_index] * 100),
		player_hp, str(w["name"]), ammo_text, "（裝彈中）" if reloading else ""]
	var mode_names := {"lobby": "主大廳", "training": "訓練場", "arena": "1v1 競技場"}
	var mode_name: String = str(mode_names.get(mode, mode))
	score_label.text = "%s\n訓練分 %d · 回合 %d : %d" % [mode_name, training_score, player_score, ai_score]
	# 靠近互動點顯示提示
	if message_timer <= 0:
		for p in interact_points:
			if player.global_position.distance_to(p["pos"]) < 4.2:
				message_label.text = str(p["hint"])
				break

func try_shoot() -> void:
	if shoot_cooldown > 0 or reloading:
		return
	var w: Dictionary = WEAPONS[weapon_index]
	if ammo[weapon_index] <= 0:
		show_message("沒子彈了，按 R 裝彈")
		start_reload()
		return
	shoot_cooldown = float(w["rate"])
	if weapon_index != 2:
		ammo[weapon_index] -= 1
	var from := camera.global_position
	var dir := -camera.global_transform.basis.z
	var to := from + dir * float(w["range"])
	var hit := raycast(from, to, [player.get_rid()])
	var end := to
	if not hit.is_empty():
		end = hit["position"]
		var collider: Object = hit["collider"]
		if collider.has_meta("kind"):
			match str(collider.get_meta("kind")):
				"target": damage_target(collider as StaticBody3D, int(w["damage"]))
				"ai": damage_ai(int(w["damage"]))
	if weapon_index != 2:
		spawn_tracer(from + dir * 0.8 + Vector3(0, -0.12, 0), end, Color(1, 0.85, 0.3))
	if ammo[weapon_index] == 0 and weapon_index != 2:
		start_reload()

func raycast(from: Vector3, to: Vector3, exclude: Array) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = exclude
	query.collide_with_bodies = true
	query.collide_with_areas = false
	return get_world_3d().direct_space_state.intersect_ray(query)

func spawn_tracer(from: Vector3, to: Vector3, color: Color) -> void:
	var length := from.distance_to(to)
	if length < 0.2:
		return
	var node := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.025, 0.025, length)
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bm.material = m
	node.mesh = bm
	node.position = (from + to) / 2.0
	add_child(node)
	node.look_at(to, Vector3.UP)
	tracers.append({"node": node, "life": 0.07})

func damage_target(target: StaticBody3D, dmg: int) -> void:
	var hp := int(target.get_meta("hp")) - dmg
	if hp <= 0:
		training_score += 10
		show_message("靶子倒下 +10（訓練分 %d）" % training_score)
		target.global_position = (target.get_meta("home") as Vector3) + Vector3(0, -3, 0)
		target.set_meta("hp", 50)
		await get_tree().create_timer(2.0).timeout
		if is_instance_valid(target):
			target.global_position = target.get_meta("home")
	else:
		target.set_meta("hp", hp)
		show_message("命中靶子（剩 %d HP）" % hp)

# ---------- AI：跟玩家同一套規則 ----------
func reset_ai() -> void:
	ai_hp = 100
	ai_ammo = 30
	ai_reload_timer = 0
	ai_fire_cooldown = 0
	ai_reaction_timer = 0
	ai_alert_timer = 0
	ai.global_position = ARENA_AI_POS
	ai.velocity = Vector3.ZERO
	ai_yaw = PI / 2.0 # 面向玩家出生點方向（-X）
	ai_waypoint = ARENA_AI_POS + Vector3(-8, 0, 0)

func damage_ai(dmg: int) -> void:
	if mode != "arena":
		return
	ai_hp -= dmg
	ai_alert_timer = 4.0
	show_message("命中 AI 水豚（剩 %d HP）" % maxi(ai_hp, 0))
	if ai_hp <= 0:
		player_score += 1
		if player_score >= 5:
			show_message("你贏了 5 回合！按 L 回大廳，或繼續打")
			player_score = 0
			ai_score = 0
		else:
			show_message("拿下一回合 %d : %d" % [player_score, ai_score])
		reset_ai()
		player_hp = 100
		teleport(ARENA_PLAYER_POS, "arena", -PI / 2)

func damage_player(dmg: int) -> void:
	player_hp -= dmg
	if player_hp <= 0:
		ai_score += 1
		if ai_score >= 5:
			show_message("AI 拿下 5 回合…按 L 回大廳再挑戰")
			player_score = 0
			ai_score = 0
		else:
			show_message("你倒下了 %d : %d，重新開始回合" % [player_score, ai_score])
		player_hp = 100
		reset_ai()
		teleport(ARENA_PLAYER_POS, "arena", -PI / 2)
	else:
		show_message("被 AI 打中（剩 %d HP）" % player_hp)

func ai_has_los() -> bool:
	var from := ai.global_position + Vector3(0, 1.5, 0)
	var to := player.global_position + Vector3(0, 1.3, 0)
	var hit := raycast(from, to, [ai.get_rid()])
	if hit.is_empty():
		return true
	return hit["collider"] == player

func _update_ai(delta: float) -> void:
	var to_player := player.global_position - ai.global_position
	to_player.y = 0
	var dist := to_player.length()
	var target_yaw := atan2(-to_player.x, -to_player.z)
	var los := dist < 42.0 and ai_has_los()
	if los:
		ai_alert_timer = 3.0
		ai_reaction_timer += delta
	else:
		ai_reaction_timer = 0.0
	ai_alert_timer = maxf(0, ai_alert_timer - delta)
	ai_fire_cooldown = maxf(0, ai_fire_cooldown - delta)
	if ai_reload_timer > 0:
		ai_reload_timer -= delta
		if ai_reload_timer <= 0:
			ai_ammo = 30
	# 移動：巡邏點 + 橫移 + 避障探針（不能穿牆，跟玩家一樣碰撞）
	ai_waypoint_timer -= delta
	ai_strafe_timer -= delta
	if ai_strafe_timer <= 0:
		ai_strafe_timer = rng.randf_range(0.8, 1.8)
		ai_strafe_dir = -ai_strafe_dir if rng.randf() < 0.6 else ai_strafe_dir
	var desired := Vector3.ZERO
	if ai_alert_timer > 0:
		# 交戰距離保持 9~18m，左右橫移
		var forward := to_player.normalized()
		var side := Vector3(-forward.z, 0, forward.x) * ai_strafe_dir
		if dist > 18.0:
			desired += forward
		elif dist < 9.0:
			desired -= forward * 0.8
		desired += side * 0.85
	else:
		if ai_waypoint_timer <= 0 or ai.global_position.distance_to(ai_waypoint) < 2.0:
			ai_waypoint_timer = rng.randf_range(2.5, 4.5)
			ai_waypoint = Vector3(70 + rng.randf_range(-16, 16), 1.2, rng.randf_range(-12, 12))
		var to_wp := ai_waypoint - ai.global_position
		to_wp.y = 0
		if to_wp.length() > 0.5:
			desired = to_wp.normalized()
	# 避障：前方有掩體就往旁邊繞
	if desired.length() > 0.01:
		desired = desired.normalized()
		var probe_from := ai.global_position + Vector3(0, 1.0, 0)
		var probe := raycast(probe_from, probe_from + desired * 2.4, [ai.get_rid(), player.get_rid()])
		if not probe.is_empty():
			var side := Vector3(-desired.z, 0, desired.x)
			var left := raycast(probe_from, probe_from + side * 2.4, [ai.get_rid(), player.get_rid()])
			desired = side if left.is_empty() else -side
	var speed := 4.6 if ai_alert_timer > 0 else 3.4
	var vy := ai.velocity.y
	if ai.is_on_floor():
		vy = -0.5
		if rng.randf() < delta * 0.25 and ai_alert_timer > 0:
			vy = 6.0 # 偶爾跳，跟玩家一樣能跳
	else:
		vy -= 16.0 * delta
	ai.velocity = Vector3(desired.x * speed, vy, desired.z * speed)
	ai.move_and_slide()
	# 轉向：有限轉速，不能瞬間 180 鎖定
	var face_target := target_yaw if ai_alert_timer > 0 else atan2(-desired.x, -desired.z)
	if desired.length() > 0.01 or ai_alert_timer > 0:
		ai_yaw = turn_toward(ai_yaw, face_target, 2.4 * delta)
	ai.rotation.y = ai_yaw
	# 開火：面向目標 + 視線 + 反應時間 + 彈藥，缺一不可
	if ai_can_fire(ai_yaw, target_yaw, los, ai_reaction_timer > 0.45, ai_ammo, ai_reload_timer > 0) and ai_fire_cooldown <= 0:
		if ai_burst_left <= 0:
			ai_burst_left = rng.randi_range(3, 6)
		ai_burst_left -= 1
		ai_ammo -= 1
		ai_fire_cooldown = 0.14 if ai_burst_left > 0 else rng.randf_range(0.55, 0.95)
		var from := ai.global_position + Vector3(0, 1.35, 0) + Basis(Vector3.UP, ai_yaw) * Vector3(0.18, 0, -0.9)
		var aim := player.global_position + Vector3(rng.randf_range(-0.35, 0.35), rng.randf_range(0.9, 1.6), rng.randf_range(-0.35, 0.35))
		spawn_tracer(from, aim, Color(1, 0.4, 0.3))
		# 命中率依距離，掩體擋住就不會中（los 已檢查）
		var hit_chance := clampf(0.62 - dist * 0.012, 0.18, 0.55)
		if rng.randf() < hit_chance:
			damage_player(rng.randi_range(7, 13))
		if ai_ammo <= 0:
			ai_reload_timer = 1.6
			show_message("AI 裝彈中，趁現在！")

func _update_npcs(delta: float) -> void:
	for n in npcs:
		n["phase"] += delta * float(n["speed"])
		var node := n["node"] as Node3D
		var home := n["home"] as Vector3
		var offset := Vector3(sin(n["phase"]) * 3.0, absf(sin(n["phase"] * 4.0)) * 0.06, cos(n["phase"] * 0.7) * 2.0)
		node.global_position = home + offset
		node.rotation.y = -n["phase"] + PI / 2.0
