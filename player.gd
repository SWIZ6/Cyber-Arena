class_name Player
extends CharacterBody3D

const MAX_SPEED: float = 11.0
const ACCEL: float = 12.0
const AIR_ACCEL: float = 3.5
const FRICTION: float = 6.0
const JUMP_VELOCITY: float = 6.5
const MOUSE_SENS: float = 0.002
const frags_to_win: int = 10

var gravity: float = float(ProjectSettings.get_setting("physics/3d/default_gravity")) * 1.5
var health: int = 100
var frags: int = 0
var local_player_name: String = "CyberPlayer"
static var global_scores: Dictionary = {}

static func reset_room_leaderboard() -> void:
	global_scores.clear()

var is_grounded: bool = true
var world_gun_recoil: float = 0.0
var is_dying: bool = false

@export var is_bot: bool = false
@export var bot_difficulty: int = 3
var nav_agent: NavigationAgent3D = null
var bot_shoot_cooldown: float = 0.0
var bot_target: Node3D = null
var bot_target_update_timer: float = 0.0
var bot_strafe_dir: float = 1.0
var bot_strafe_timer: float = 0.0
var bot_jump_timer: float = 0.0
var bot_aim_offset: Vector3 = Vector3.ZERO
var bot_aim_recalc_timer: float = 0.0
var _explosion_wav: AudioStreamWAV = null

const ARENA_PATROL_POINTS: Array[Vector3] = [
	Vector3(0.0, 1.0, 0.0),       # Central reactor bunker interior
	Vector3(12.0, 1.0, 12.0),     # Northeast sector / medkit & jump pad
	Vector3(-12.0, 1.0, 12.0),    # Northwest sector / medkit & jump pad
	Vector3(12.0, 1.0, -12.0),    # Southeast sector / medkit & jump pad
	Vector3(-12.0, 1.0, -12.0),   # Southwest sector / medkit & jump pad
	Vector3(11.0, 1.0, 0.0),      # East doorway corridor
	Vector3(-11.0, 1.0, 0.0),     # West doorway corridor
	Vector3(0.0, 1.0, 11.0),      # South doorway corridor
	Vector3(0.0, 1.0, -11.0),     # North doorway corridor
	Vector3(16.0, 1.0, 0.0),      # Outer East arena ring
	Vector3(-16.0, 1.0, 0.0),     # Outer West arena ring
	Vector3(0.0, 1.0, 16.0),      # Outer South arena ring
	Vector3(0.0, 1.0, -16.0),     # Outer North arena ring
]

var bot_patrol_target: Vector3 = Vector3.ZERO
var bot_patrol_timer: float = 0.0
var bot_nav_update_timer: float = 0.0
var bot_last_nav_target: Vector3 = Vector3.INF
var bot_stuck_timer: float = 0.0
var bot_last_pos: Vector3 = Vector3.ZERO
var bot_stuck_sample_timer: float = 0.0
var bot_stuck_sample_pos: Vector3 = Vector3.ZERO

func _is_bot_node() -> bool:
	return is_bot or name.begins_with("Bot_") or name.begins_with("bot_") or name.begins_with("Bot-") or (name.to_int() >= 100 and name.to_int() <= 110)

func _get_player_id() -> int:
	if _is_bot_node():
		if name.begins_with("Bot_") or name.begins_with("bot_"):
			return 100 + name.get_slice("_", 1).to_int()
		if name.to_int() >= 100 and name.to_int() <= 110:
			return name.to_int()
		return 101
	var pid: int = name.to_int()
	if pid > 0:
		return pid
	return multiplayer.get_unique_id() if multiplayer and multiplayer.has_multiplayer_peer() else 1

func _find_player_node(pid: int) -> Node:
	var arena = get_parent()
	if not arena:
		return null
	var direct = arena.get_node_or_null(str(pid))
	if direct:
		return direct
	if pid >= 100 and pid <= 110:
		var b = arena.get_node_or_null("Bot_" + str(pid - 100))
		if b:
			return b
	for child in arena.get_children():
		if child is CharacterBody3D and child.has_method("_get_player_id") and child._get_player_id() == pid:
			return child
	return null

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var raycast: RayCast3D = $Head/Camera3D/RayCast3D
@onready var hud: CanvasLayer = $HUD
@onready var fps_label: Label = $HUD/FPSLabel
@onready var crosshair: ColorRect = $HUD/Crosshair
@onready var body_mesh: MeshInstance3D = $MeshInstance3D

const SOLDIER_SCENE: PackedScene = preload("res://soldier.glb")
const LASER_GUN_SCENE: PackedScene = preload("res://laser_gun.glb")

var gun_barrel: Node3D
var world_gun: Node3D
var win_label: Label
var win_panel: PanelContainer
var win_title: Label
var win_timer: Tween
var death_banner: PanelContainer
var death_banner_label: Label
var killfeed_panel: PanelContainer
var killfeed_label: Label
var killfeed_timer: Tween
var nametag: Label3D
var leaderboard_panel: PanelContainer
var leaderboard_vbox: VBoxContainer
var pause_menu: PanelContainer
var damage_overlay: ColorRect
var damage_tween: Tween
var sfx_laser: AudioStreamPlayer3D

var soldier_instance: Node3D
var soldier_anim: AnimationPlayer
var skel: Skeleton3D
var hand_attachment: BoneAttachment3D
var bone_r_arm: int = -1
var bone_r_forearm: int = -1
var bone_r_hand: int = -1
var bone_l_arm: int = -1
var bone_l_forearm: int = -1
var bone_l_hand: int = -1

func _enter_tree() -> void:
	if _is_bot_node():
		is_bot = true
		set_multiplayer_authority(1)
	else:
		is_bot = false
		set_multiplayer_authority(name.to_int())
	if has_node("MultiplayerSynchronizer"):
		$MultiplayerSynchronizer.set_multiplayer_authority(get_multiplayer_authority())

func _ready() -> void:
	add_to_group("shootable")
	add_to_group("players")

	if _is_bot_node():
		is_bot = true

	if has_node("MultiplayerSynchronizer"):
		$MultiplayerSynchronizer.set_multiplayer_authority(get_multiplayer_authority())

	bot_stuck_sample_pos = global_position

	var arena: Node = get_parent()
	if arena and "typed_player_name" in arena and str(arena.typed_player_name).strip_edges() != "" and not is_bot:
		local_player_name = str(arena.typed_player_name).strip_edges()

	# Build 3D Railguns: Viewmodel (first-person) and World Model (third-person hand)
	_create_gun_viewmodel()
	_create_world_gun()
	# Load authentic retro Quake 3 style low-poly sci-fi soldier
	_setup_soldier_model()
	# Setup overhead nametag for 3D world representation
	_setup_nametag()
	# Build in-game HUD extensions (Leaderboard, Win Banner, Hit Overlay, Pause Menu) only for local human player
	if is_multiplayer_authority() and not is_bot:
		_setup_hud_extensions()
	# Setup 100% procedural 16-bit PCM laser audio
	_setup_audio()

	if is_bot:
		camera.current = false
		hud.visible = false
		body_mesh.visible = false
		if soldier_instance: soldier_instance.visible = true
		gun_barrel.visible = false
		if world_gun: world_gun.visible = true
		_respawn_random()
		_setup_bot_navigation()
		var bot_id: int = _get_player_id()
		global_scores[bot_id] = { "name": local_player_name, "frags": frags, "id": bot_id }
	elif is_multiplayer_authority():
		camera.current = true
		hud.visible = true
		body_mesh.visible = false
		if soldier_instance: soldier_instance.visible = false
		gun_barrel.visible = true
		if world_gun: world_gun.visible = false
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		_respawn_random()
		var my_id: int = _get_player_id()
		global_scores[my_id] = { "name": local_player_name, "frags": frags, "id": my_id }
		_update_leaderboard_display()
		if multiplayer and multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
			request_room_leaderboard.rpc_id(1, my_id, local_player_name)
	else:
		camera.current = false
		hud.visible = false
		body_mesh.visible = false
		if soldier_instance: soldier_instance.visible = true
		gun_barrel.visible = false
		if world_gun: world_gun.visible = true

func _build_laser_gun_model() -> Node3D:
	var container = Node3D.new()
	var model = LASER_GUN_SCENE.instantiate()
	var s = 0.038
	model.scale = Vector3(s, s, s)
	model.rotation_degrees = Vector3(0, 90, 0)
	model.position = Vector3(0, 0.75 * s, -4.9 * s)
	container.add_child(model)
	return container

func _setup_soldier_model() -> void:
	body_mesh.visible = false

	soldier_instance = SOLDIER_SCENE.instantiate()
	soldier_instance.name = "SoldierModel"
	soldier_instance.position = Vector3(0, -1.0, 0)
	add_child(soldier_instance)

	soldier_anim = soldier_instance.find_child("AnimationPlayer", true, false)
	if soldier_anim:
		for anim_name in soldier_anim.get_animation_list():
			var a = soldier_anim.get_animation(anim_name)
			a.loop_mode = Animation.LOOP_LINEAR
			# Strip only arm and hand bone tracks so fingers and legs animate smoothly!
			for t in range(a.get_track_count() - 1, -1, -1):
				var p = str(a.track_get_path(t))
				if p.ends_with(":mixamorig_RightArm") or p.ends_with(":mixamorig_RightForeArm") or p.ends_with(":mixamorig_RightHand") or p.ends_with(":mixamorig_LeftArm") or p.ends_with(":mixamorig_LeftForeArm") or p.ends_with(":mixamorig_LeftHand"):
					a.remove_track(t)
		soldier_anim.play("Idle")

	# Cache bone indices and attach world gun to the right hand
	skel = soldier_instance.find_child("Skeleton3D", true, false)
	if skel:
		bone_r_arm = skel.find_bone("mixamorig_RightArm")
		bone_r_forearm = skel.find_bone("mixamorig_RightForeArm")
		bone_r_hand = skel.find_bone("mixamorig_RightHand")
		bone_l_arm = skel.find_bone("mixamorig_LeftArm")
		bone_l_forearm = skel.find_bone("mixamorig_LeftForeArm")
		bone_l_hand = skel.find_bone("mixamorig_LeftHand")

		# Attach the world gun directly to the soldier's right hand bone!
		hand_attachment = BoneAttachment3D.new()
		hand_attachment.name = "RightHandAttachment"
		hand_attachment.bone_name = "mixamorig_RightHand"
		skel.add_child(hand_attachment)

		# Scale 100 to compensate for Character 0.01 scale so world_gun is exactly 1.0 real-world scale
		if world_gun:
			world_gun.scale = Vector3(100.0, 100.0, 100.0)
			world_gun.position = Vector3(-0.8, 6.5, 1.5)
			hand_attachment.add_child(world_gun)

	# Customize the visor with the player's glowing neon color!
	var visor_mesh: MeshInstance3D = soldier_instance.find_child("vanguard_visor", true, false)
	if visor_mesh:
		var visor_mat = StandardMaterial3D.new()
		visor_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		visor_mat.albedo_color = Color.from_hsv(fmod(name.to_int() * 0.27, 1.0), 0.85, 1.0)
		visor_mat.emission_enabled = true
		visor_mat.emission = visor_mat.albedo_color
		visor_mat.emission_energy_multiplier = 1.3
		visor_mesh.material_override = visor_mat

func _create_gun_viewmodel() -> void:
	gun_barrel = _build_laser_gun_model()
	gun_barrel.name = "GunViewmodel"
	gun_barrel.position = Vector3(0.24, -0.18, -0.42)
	camera.add_child(gun_barrel)

func _create_world_gun() -> void:
	world_gun = _build_laser_gun_model()
	world_gun.name = "WorldGun"

func get_muzzle_position() -> Vector3:
	if is_multiplayer_authority():
		if gun_barrel:
			return gun_barrel.to_global(Vector3(0, 0.074, -0.494))
		return camera.global_position
	else:
		if world_gun and world_gun.visible:
			return world_gun.to_global(Vector3(0, 0.074, -0.494))
		return head.global_position

func _setup_nametag() -> void:
	nametag = Label3D.new()
	nametag.name = "Nametag"
	nametag.position = Vector3(0, 1.25, 0)
	nametag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	nametag.no_depth_test = false
	nametag.fixed_size = true
	nametag.font_size = 14
	nametag.outline_size = 4
	nametag.outline_modulate = Color(0, 0, 0, 0.95)
	nametag.modulate = Color("#00f0ff") if not is_bot else Color("#ffd700")
	nametag.text = local_player_name
	nametag.visible = false
	add_child(nametag)

func _update_nametag_visibility() -> void:
	if not nametag:
		return
	# Local first-person human player does not need a nametag floating in front of their eyes
	if is_multiplayer_authority() and not is_bot:
		nametag.visible = false
		return
	if is_dying:
		nametag.visible = false
		return
	if nametag.text != local_player_name:
		nametag.text = local_player_name

	if not is_inside_tree():
		nametag.visible = false
		return
	var w3d = get_world_3d()
	if not w3d:
		nametag.visible = false
		return

	var cam: Camera3D = null
	var local_p = _find_local_hud_player()
	if local_p and "camera" in local_p and local_p.camera is Camera3D and local_p.camera.is_inside_tree():
		cam = local_p.camera
	else:
		var vp = get_viewport()
		if vp:
			cam = vp.get_camera_3d()

	if not cam:
		nametag.visible = false
		return

	# Do not display if behind the camera
	var tag_pos: Vector3 = nametag.global_position
	if cam.is_position_behind(tag_pos):
		nametag.visible = false
		return

	# Max visible range: 50m
	var cam_pos: Vector3 = cam.global_position
	var dist_sq: float = cam_pos.distance_squared_to(tag_pos)
	if dist_sq > 2500.0 or dist_sq < 0.1:
		nametag.visible = false
		return

	# Line-of-sight raycast: don't display when behind the wall
	var space_state = w3d.direct_space_state
	var query = PhysicsRayQueryParameters3D.create(cam_pos, tag_pos)
	query.collision_mask = 1
	var excludes: Array[RID] = [get_rid()]
	if local_p and local_p is CollisionObject3D:
		excludes.append(local_p.get_rid())
	query.exclude = excludes
	var result = space_state.intersect_ray(query)
	if result:
		var collider = result.get("collider")
		if collider and not (collider is CharacterBody3D):
			# Occluded by map wall, pillar, bunker roof, or floor -> hide!
			nametag.visible = false
			return
	nametag.visible = true

func _setup_hud_extensions() -> void:
	# 1. Full-Screen Hit Reaction Overlay (Subtle Red Flash)
	damage_overlay = ColorRect.new()
	damage_overlay.name = "DamageOverlay"
	damage_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	damage_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	damage_overlay.color = Color(1.0, 0.0, 0.0, 0.0)
	hud.add_child(damage_overlay)
	hud.move_child(damage_overlay, 0)

	# 2. Prominent Death Banner (Displays "💀 KILLED BY [KILLER]" when eliminated)
	death_banner = PanelContainer.new()
	death_banner.name = "DeathBanner"
	death_banner.visible = false
	death_banner.custom_minimum_size = Vector2(420, 60)
	death_banner.anchor_left = 0.5
	death_banner.anchor_right = 0.5
	death_banner.anchor_top = 0.58
	death_banner.anchor_bottom = 0.58
	death_banner.offset_left = -210.0
	death_banner.offset_right = 210.0
	death_banner.offset_top = -30.0
	death_banner.offset_bottom = 30.0

	var d_style: StyleBoxFlat = StyleBoxFlat.new()
	d_style.bg_color = Color(0.12, 0.02, 0.03, 0.88)
	d_style.border_color = Color(1.0, 0.15, 0.25, 0.9)
	d_style.border_width_left = 2
	d_style.border_width_top = 2
	d_style.border_width_right = 2
	d_style.border_width_bottom = 2
	d_style.corner_radius_top_left = 6
	d_style.corner_radius_top_right = 6
	d_style.corner_radius_bottom_left = 6
	d_style.corner_radius_bottom_right = 6
	d_style.content_margin_left = 15.0
	d_style.content_margin_right = 15.0
	death_banner.add_theme_stylebox_override("panel", d_style)

	death_banner_label = Label.new()
	death_banner_label.name = "DeathBannerLabel"
	death_banner_label.text = "💀 KILLED BY ENEMY"
	death_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	death_banner_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	death_banner_label.add_theme_font_size_override("font_size", 20)
	death_banner_label.add_theme_color_override("font_color", Color("#ff3355"))
	death_banner_label.add_theme_constant_override("outline_size", 4)
	death_banner_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
	death_banner.add_child(death_banner_label)
	hud.add_child(death_banner)

	# 3. Room-Wide Killfeed Notification Banner (Top-Center)
	killfeed_panel = PanelContainer.new()
	killfeed_panel.name = "KillfeedPanel"
	killfeed_panel.visible = false
	killfeed_panel.custom_minimum_size = Vector2(380, 36)
	killfeed_panel.anchor_left = 0.5
	killfeed_panel.anchor_right = 0.5
	killfeed_panel.anchor_top = 0.08
	killfeed_panel.anchor_bottom = 0.08
	killfeed_panel.offset_left = -190.0
	killfeed_panel.offset_right = 190.0
	killfeed_panel.offset_top = 0.0
	killfeed_panel.offset_bottom = 36.0

	var k_style: StyleBoxFlat = StyleBoxFlat.new()
	k_style.bg_color = Color(0.04, 0.06, 0.12, 0.85)
	k_style.border_color = Color(0.0, 0.85, 1.0, 0.6)
	k_style.border_width_left = 1
	k_style.border_width_top = 1
	k_style.border_width_right = 1
	k_style.border_width_bottom = 1
	k_style.corner_radius_top_left = 4
	k_style.corner_radius_top_right = 4
	k_style.corner_radius_bottom_left = 4
	k_style.corner_radius_bottom_right = 4
	killfeed_panel.add_theme_stylebox_override("panel", k_style)

	killfeed_label = Label.new()
	killfeed_label.name = "KillfeedLabel"
	killfeed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	killfeed_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	killfeed_label.add_theme_font_size_override("font_size", 14)
	killfeed_label.add_theme_color_override("font_color", Color("#c8e8ff"))
	killfeed_label.add_theme_constant_override("outline_size", 3)
	killfeed_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
	killfeed_panel.add_child(killfeed_label)
	hud.add_child(killfeed_panel)

	# 4. 10-Frag Match Winner Banner
	win_panel = PanelContainer.new()
	win_panel.name = "WinBannerPanel"
	win_panel.visible = false
	win_panel.custom_minimum_size = Vector2(560, 110)
	win_panel.anchor_left = 0.5
	win_panel.anchor_right = 0.5
	win_panel.anchor_top = 0.22
	win_panel.anchor_bottom = 0.22
	win_panel.offset_left = -280.0
	win_panel.offset_right = 280.0
	win_panel.offset_top = -55.0
	win_panel.offset_bottom = 55.0

	var win_style: StyleBoxFlat = StyleBoxFlat.new()
	win_style.bg_color = Color(0.04, 0.07, 0.15, 0.92)
	win_style.border_color = Color(1.0, 0.84, 0.0, 0.9) # Gold border
	win_style.border_width_left = 3
	win_style.border_width_top = 3
	win_style.border_width_right = 3
	win_style.border_width_bottom = 3
	win_style.corner_radius_top_left = 8
	win_style.corner_radius_top_right = 8
	win_style.corner_radius_bottom_left = 8
	win_style.corner_radius_bottom_right = 8
	win_style.content_margin_left = 20.0
	win_style.content_margin_right = 20.0
	win_style.content_margin_top = 15.0
	win_style.content_margin_bottom = 15.0
	win_panel.add_theme_stylebox_override("panel", win_style)

	var win_vbox: VBoxContainer = VBoxContainer.new()
	win_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	win_vbox.add_theme_constant_override("separation", 6)
	win_panel.add_child(win_vbox)

	win_title = Label.new()
	win_title.name = "WinTitle"
	win_title.text = "🏆 WINNER 🏆"
	win_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	win_title.add_theme_font_size_override("font_size", 28)
	win_title.add_theme_color_override("font_color", Color("#ffd700"))
	win_title.add_theme_constant_override("outline_size", 6)
	win_title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
	win_vbox.add_child(win_title)
	win_label = win_title

	var win_sub: Label = Label.new()
	win_sub.text = "MATCH RESETTING — ALL FRAGS SET TO ZERO!"
	win_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	win_sub.add_theme_font_size_override("font_size", 14)
	win_sub.add_theme_color_override("font_color", Color("#00f0ff"))
	win_vbox.add_child(win_sub)

	hud.add_child(win_panel)

	# 5. Dedicated Side-Screen HUD Live Leaderboard (Top-Right)
	leaderboard_panel = PanelContainer.new()
	leaderboard_panel.name = "LeaderboardPanel"
	leaderboard_panel.anchor_left = 1.0
	leaderboard_panel.anchor_right = 1.0
	leaderboard_panel.anchor_top = 0.0
	leaderboard_panel.anchor_bottom = 0.0
	leaderboard_panel.offset_left = -295.0
	leaderboard_panel.offset_top = 18.0
	leaderboard_panel.offset_right = -18.0
	leaderboard_panel.offset_bottom = 180.0
	leaderboard_panel.custom_minimum_size = Vector2(275.0, 90.0)

	var panel_style: StyleBoxFlat = StyleBoxFlat.new()
	panel_style.bg_color = Color(0.04, 0.07, 0.12, 0.82)
	panel_style.border_color = Color(0.0, 0.85, 1.0, 0.75)
	panel_style.border_width_left = 2
	panel_style.border_width_top = 1
	panel_style.border_width_right = 1
	panel_style.border_width_bottom = 1
	panel_style.corner_radius_top_left = 4
	panel_style.corner_radius_top_right = 4
	panel_style.corner_radius_bottom_left = 4
	panel_style.corner_radius_bottom_right = 4
	panel_style.content_margin_left = 10.0
	panel_style.content_margin_right = 10.0
	panel_style.content_margin_top = 8.0
	panel_style.content_margin_bottom = 8.0
	leaderboard_panel.add_theme_stylebox_override("panel", panel_style)

	var outer_box: VBoxContainer = VBoxContainer.new()
	outer_box.add_theme_constant_override("separation", 6)
	leaderboard_panel.add_child(outer_box)

	var title_lbl: Label = Label.new()
	title_lbl.text = "⚡ LIVE LEADERBOARD"
	title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_lbl.add_theme_font_size_override("font_size", 13)
	title_lbl.add_theme_color_override("font_color", Color("#00f0ff"))
	outer_box.add_child(title_lbl)

	var hsep: HSeparator = HSeparator.new()
	var sep_style: StyleBoxLine = StyleBoxLine.new()
	sep_style.color = Color(0.0, 0.85, 1.0, 0.35)
	sep_style.thickness = 1
	hsep.add_theme_stylebox_override("separator", sep_style)
	outer_box.add_child(hsep)

	leaderboard_vbox = VBoxContainer.new()
	leaderboard_vbox.name = "LeaderboardList"
	leaderboard_vbox.add_theme_constant_override("separation", 3)
	outer_box.add_child(leaderboard_vbox)

	hud.add_child(leaderboard_panel)
	_update_leaderboard_display()

	# 4. Esc Pause Menu
	pause_menu = PanelContainer.new()
	pause_menu.name = "PauseMenu"
	pause_menu.visible = false
	pause_menu.custom_minimum_size = Vector2(260, 200)
	pause_menu.anchor_left = 0.5
	pause_menu.anchor_top = 0.5
	pause_menu.anchor_right = 0.5
	pause_menu.anchor_bottom = 0.5
	pause_menu.offset_left = -130.0
	pause_menu.offset_top = -100.0
	pause_menu.offset_right = 130.0
	pause_menu.offset_bottom = 100.0

	var vbox = VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 10)
	pause_menu.add_child(vbox)

	var title = Label.new()
	title.text = "=== PAUSED ==="
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color("#00f0ff"))
	vbox.add_child(title)

	var resume_btn = Button.new()
	resume_btn.text = "RESUME"
	resume_btn.pressed.connect(_toggle_pause)
	vbox.add_child(resume_btn)

	var home_btn = Button.new()
	home_btn.text = "BACK TO HOME"
	home_btn.pressed.connect(func():
		reset_room_leaderboard()
		multiplayer.multiplayer_peer = null
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		get_tree().reload_current_scene()
	)
	vbox.add_child(home_btn)

	var quit_btn = Button.new()
	quit_btn.text = "QUIT GAME"
	quit_btn.pressed.connect(func(): get_tree().quit())
	vbox.add_child(quit_btn)

	hud.add_child(pause_menu)

func _setup_audio() -> void:
	sfx_laser = AudioStreamPlayer3D.new()
	sfx_laser.name = "LaserSFX"
	sfx_laser.stream = _get_laser_sound()
	sfx_laser.max_distance = 45.0
	sfx_laser.unit_size = 12.0
	add_child(sfx_laser)

var _laser_wav: AudioStreamWAV = null

func _get_laser_sound() -> AudioStreamWAV:
	if _laser_wav != null:
		return _laser_wav

	var mix_rate := 22050
	var duration := 0.18
	var num_samples := int(duration * mix_rate)
	var data := PackedByteArray()
	data.resize(num_samples * 2)

	var phase := 0.0
	for i in range(num_samples):
		var t := float(i) / float(num_samples)
		var freq := lerpf(1200.0, 300.0, pow(t, 0.4))
		phase += freq / float(mix_rate)

		var env := pow(1.0 - t, 1.5)
		var sample := sin(phase * TAU)
		var pcm_val := int(clampf(sample * env * 0.4, -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 2, pcm_val)

	_laser_wav = AudioStreamWAV.new()
	_laser_wav.format = AudioStreamWAV.FORMAT_16_BITS
	_laser_wav.mix_rate = mix_rate
	_laser_wav.stereo = false
	_laser_wav.data = data
	return _laser_wav

func _get_explosion_sound() -> AudioStreamWAV:
	if _explosion_wav != null:
		return _explosion_wav

	var mix_rate: int = 22050
	var duration: float = 0.45
	var num_samples: int = int(duration * float(mix_rate))
	var data: PackedByteArray = PackedByteArray()
	data.resize(num_samples * 2)

	var phase: float = 0.0
	for i in range(num_samples):
		var t: float = float(i) / float(num_samples)
		var freq: float = lerpf(180.0, 32.0, pow(t, 0.4))
		phase += freq / float(mix_rate)

		var bass: float = sin(phase * TAU) * pow(1.0 - t, 0.8)
		var noise: float = randf_range(-1.0, 1.0) * pow(1.0 - t, 2.0)
		var sample: float = (bass * 0.65) + (noise * 0.35)
		var pcm_val: int = int(clampf(sample * 0.6, -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 2, pcm_val)

	_explosion_wav = AudioStreamWAV.new()
	_explosion_wav.format = AudioStreamWAV.FORMAT_16_BITS
	_explosion_wav.mix_rate = mix_rate
	_explosion_wav.stereo = false
	_explosion_wav.data = data
	return _explosion_wav

func _setup_bot_navigation() -> void:
	nav_agent = NavigationAgent3D.new()
	nav_agent.name = "BotNavAgent"
	nav_agent.path_desired_distance = 1.2
	nav_agent.target_desired_distance = 1.5
	add_child(nav_agent)

func _toggle_pause() -> void:
	if not (multiplayer and multiplayer.has_multiplayer_peer()) or not is_multiplayer_authority():
		return
	if pause_menu:
		pause_menu.visible = not pause_menu.visible
		if pause_menu.visible:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		else:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

func _process(delta: float) -> void:
	_update_nametag_visibility()
	var horiz_speed: float = Vector2(velocity.x, velocity.z).length()

	# 1. Animate the 3D Soldier Model and sync movement/animations across LAN
	if soldier_anim and soldier_instance and soldier_instance.visible:

		if not is_grounded:
			# Airborne / Jumping / Launchpad state: dynamic athletic leap pose
			if soldier_anim.current_animation != "Run":
				soldier_anim.play("Run", 0.15)
			soldier_anim.speed_scale = 0.35
		elif horiz_speed > 0.4:
			# Running state (synchronized with network velocity and direction)
			if soldier_anim.current_animation != "Run":
				soldier_anim.play("Run", 0.15)
			# Support running forward and backward
			var forward_dot = -transform.basis.z.dot(velocity.normalized())
			var dir_sign = 1.0 if forward_dot >= -0.2 else -1.0
			soldier_anim.speed_scale = dir_sign * clamp(horiz_speed / 7.0, 0.6, 1.6)
		else:
			# Standing Idle
			if soldier_anim.current_animation != "Idle":
				soldier_anim.play("Idle", 0.2)
			soldier_anim.speed_scale = 1.0

		# 2. Pose the arms into an authentic two-handed ready-to-fire combat shooting stance
		if skel:
			var aim_pitch = head.rotation.x
			# Right arm raised in firing stance with vertical aim tracking
			var q_r_arm = Quaternion.from_euler(Vector3(deg_to_rad(65) - aim_pitch * 0.7, deg_to_rad(-15), deg_to_rad(35)))
			var q_r_forearm = Quaternion.from_euler(Vector3(deg_to_rad(40), deg_to_rad(10), deg_to_rad(0)))
			var q_r_hand = Quaternion.from_euler(Vector3(deg_to_rad(10), deg_to_rad(0), deg_to_rad(0)))

			# Left arm reaching across chest supporting the rifle barrel
			var q_l_arm = Quaternion.from_euler(Vector3(deg_to_rad(-85) - aim_pitch * 0.5, deg_to_rad(-25), deg_to_rad(55)))
			var q_l_forearm = Quaternion.from_euler(Vector3(deg_to_rad(-55), deg_to_rad(20), deg_to_rad(0)))
			var q_l_hand = Quaternion.from_euler(Vector3(deg_to_rad(0), deg_to_rad(0), deg_to_rad(0)))

			if bone_r_arm != -1: skel.set_bone_pose_rotation(bone_r_arm, q_r_arm)
			if bone_r_forearm != -1: skel.set_bone_pose_rotation(bone_r_forearm, q_r_forearm)
			if bone_r_hand != -1: skel.set_bone_pose_rotation(bone_r_hand, q_r_hand)
			if bone_l_arm != -1: skel.set_bone_pose_rotation(bone_l_arm, q_l_arm)
			if bone_l_forearm != -1: skel.set_bone_pose_rotation(bone_l_forearm, q_l_forearm)
			if bone_l_hand != -1: skel.set_bone_pose_rotation(bone_l_hand, q_l_hand)

		# 3. Orient the gun firmly in the right hand aligned with the player's aim pitch
		if hand_attachment and world_gun and world_gun.visible and soldier_instance:
			var b_hand_local = (soldier_instance.global_transform.basis.inverse() * hand_attachment.global_transform.basis).orthonormalized()
			var target_local = Basis(Vector3.RIGHT, head.rotation.x)
			var local_gun_basis = (b_hand_local.inverse() * target_local).orthonormalized()
			world_gun.transform.basis = local_gun_basis.scaled(Vector3(100.0, 100.0, 100.0))

			# Recoil recovery: smooth return to resting position in hand
			world_gun_recoil = move_toward(world_gun_recoil, 0.0, 3.0 * delta)
			world_gun.position = Vector3(-0.8, 6.5, 1.5) + local_gun_basis * Vector3(0, 0, world_gun_recoil * 100.0)

	if not (multiplayer and multiplayer.has_multiplayer_peer()) or not is_multiplayer_authority():
		return

	# Smoothly recover the 3D first-person gun from recoil back to resting position
	if gun_barrel:
		gun_barrel.position.z = move_toward(gun_barrel.position.z, -0.42, 2.5 * delta)

	# Live Telemetry + Health + Frag Scoreboard in top-left HUD
	var fps: int = Engine.get_frames_per_second()
	var frame_ms: float = snappedf(1000.0 / maxf(float(fps), 1.0), 0.01)
	var speed: float = snappedf(horiz_speed, 0.1)
	fps_label.text = "HP: %d | FRAGS: %d/%d | Speed: %s m/s | FPS: %d (%s ms)" % [
		health, frags, frags_to_win, str(speed), fps, str(frame_ms)
	]

func _unhandled_input(event: InputEvent) -> void:
	if not (multiplayer and multiplayer.has_multiplayer_peer()) or not is_multiplayer_authority():
		return

	if event.is_action_pressed("ui_cancel"):
		_toggle_pause()
		return

	if pause_menu and pause_menu.visible:
		return

	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * MOUSE_SENS)
		head.rotate_x(-event.relative.y * MOUSE_SENS)
		head.rotation.x = clamp(head.rotation.x, deg_to_rad(-89), deg_to_rad(89))

	if event.is_action_pressed("shoot") and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		shoot()

func shoot() -> void:
	if is_dying or (pause_menu and pause_menu.visible):
		return

	crosshair.color = Color.RED
	get_tree().create_timer(0.08).timeout.connect(func(): crosshair.color = Color(0, 1, 1, 1))

	var start_pos: Vector3 = get_muzzle_position()

	# 1. Kick the 3D gun backward for punchy recoil
	if gun_barrel:
		gun_barrel.position.z = -0.28

	raycast.force_raycast_update()
	var end_pos: Vector3 = camera.global_position - camera.global_transform.basis.z * 100.0

	if raycast.is_colliding():
		var target: Object = raycast.get_collider()
		end_pos = raycast.get_collision_point()

		if target and target.has_method("take_damage"):
			var target_node: Node = target as Node
			var auth: int = target_node.get_multiplayer_authority()
			var my_id: int = _get_player_id()
			if multiplayer and multiplayer.has_multiplayer_peer():
				target_node.take_damage.rpc_id(auth, 35, my_id)
			else:
				target_node.take_damage(35, my_id)
		elif target and (target as Node).is_in_group("shootable"):
			(target as Node).queue_free()

	# 2. Draw a glowing 3D laser beam across ALL connected LAN screens!
	spawn_laser_beam.rpc(start_pos, end_pos)

@rpc("any_peer", "call_local")
func spawn_laser_beam(start: Vector3, end: Vector3) -> void:
	if sfx_laser:
		sfx_laser.pitch_scale = randf_range(0.95, 1.05)
		sfx_laser.play()

	var actual_start: Vector3 = start
	if not is_multiplayer_authority():
		actual_start = get_muzzle_position()
		world_gun_recoil = 0.08 # Snappy recoil kickback in the hand!

	var dist: float = actual_start.distance_to(end)
	if dist < 0.1:
		return

	var beam: CSGBox3D = CSGBox3D.new()
	beam.size = Vector3(0.05, 0.05, dist)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("#00f0ff") # Glowing Xonotic Vortex Cyan!
	mat.emission_enabled = true
	mat.emission = Color("#00f0ff")
	mat.emission_energy_multiplier = 1.4
	beam.material = mat

	var world_root: Node = get_parent() if get_parent() else self
	world_root.add_child(beam)
	beam.look_at_from_position((actual_start + end) * 0.5, end, Vector3.UP)

	# Clean Impact Flash at exact hit point
	var spark: CSGSphere3D = CSGSphere3D.new()
	spark.radius = 0.15
	spark.radial_segments = 8
	spark.rings = 4
	var smat: StandardMaterial3D = StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.albedo_color = Color("#ffffff")
	smat.emission_enabled = true
	smat.emission = Color("#ffffff")
	smat.emission_energy_multiplier = 1.5
	spark.material = smat
	world_root.add_child(spark)
	spark.global_position = end

	# Clean up beam and spark automatically in 0.10 seconds (zero memory leaks)
	get_tree().create_timer(0.10).timeout.connect(func():
		if is_instance_valid(beam): beam.queue_free()
		if is_instance_valid(spark): spark.queue_free()
	)

@rpc("any_peer", "call_local")
func take_damage(amount: int, attacker_id: int = 0) -> void:
	if not (multiplayer and multiplayer.has_multiplayer_peer()) or not is_multiplayer_authority():
		return
	if is_dying:
		return

	health -= amount

	# Hit reaction: subtle red full-screen overlay that quickly fades out (for human local player)
	if damage_overlay and not is_bot:
		if damage_tween and damage_tween.is_valid():
			damage_tween.kill()
		damage_overlay.color = Color(0.9, 0.05, 0.05, 0.32)
		damage_tween = create_tween()
		damage_tween.tween_property(damage_overlay, "color:a", 0.0, 0.28).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	if health <= 0:
		is_dying = true
		health = 0

		# Correctly attribute the frag to the attacker and broadcast kill notice
		var my_id: int = _get_player_id()
		var is_net: bool = multiplayer and multiplayer.has_multiplayer_peer()
		if is_net and not multiplayer.is_server():
			report_kill.rpc_id(1, attacker_id, my_id)
		else:
			_server_award_frag(attacker_id, my_id)

		# Trigger visual high-impact explosion across the network
		if multiplayer and multiplayer.has_multiplayer_peer():
			trigger_explosion_death.rpc()
		else:
			trigger_explosion_death()

		# Reset position and health for respawn after explosion effect
		get_tree().create_timer(0.55).timeout.connect(func() -> void:
			var angle: float = randf() * TAU
			var spawn_pos: Vector3 = Vector3(cos(angle) * 16.0, 3.0, sin(angle) * 16.0)
			if multiplayer and multiplayer.has_multiplayer_peer():
				sync_respawn.rpc(spawn_pos)
			else:
				sync_respawn(spawn_pos)
		)

@rpc("any_peer", "call_local")
func sync_respawn(spawn_pos: Vector3) -> void:
	health = 100
	is_dying = false
	global_position = spawn_pos
	velocity = Vector3.ZERO

	if is_multiplayer_authority() and not is_bot:
		if soldier_instance: soldier_instance.visible = false
		if world_gun: world_gun.visible = false
		if gun_barrel: gun_barrel.visible = true
		camera.current = true
		if death_banner:
			death_banner.visible = false
	else:
		if soldier_instance: soldier_instance.visible = true
		if world_gun: world_gun.visible = true
		if gun_barrel: gun_barrel.visible = false
		camera.current = false

@rpc("any_peer", "call_local")
func trigger_explosion_death() -> void:
	if nametag:
		nametag.visible = false
	var death_pos: Vector3 = global_position + Vector3(0.0, 0.9, 0.0)

	# 1. Immediately hide character meshes
	if soldier_instance:
		soldier_instance.visible = false
	if world_gun:
		world_gun.visible = false
	if gun_barrel:
		gun_barrel.visible = false

	var world_root: Node = get_parent() if get_parent() else self

	# 2. Expanding central fireball / plasma burst
	var fireball: CSGSphere3D = CSGSphere3D.new()
	fireball.radius = 0.5
	fireball.radial_segments = 12
	fireball.rings = 6
	var fb_mat: StandardMaterial3D = StandardMaterial3D.new()
	fb_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fb_mat.albedo_color = Color(1.0, 0.55, 0.1, 0.95)
	fb_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fireball.material = fb_mat
	world_root.add_child(fireball)
	fireball.global_position = death_pos

	var tw_fb: Tween = fireball.create_tween()
	tw_fb.set_parallel(true)
	tw_fb.tween_property(fireball, "scale", Vector3(3.5, 3.5, 3.5), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw_fb.tween_property(fb_mat, "albedo_color:a", 0.0, 0.35)
	tw_fb.chain().tween_callback(fireball.queue_free)

	# 3. Expanding shockwave ring along floor
	var shockwave: CSGTorus3D = CSGTorus3D.new()
	shockwave.inner_radius = 0.35
	shockwave.outer_radius = 0.65
	shockwave.sides = 16
	shockwave.ring_sides = 6
	var sw_mat: StandardMaterial3D = StandardMaterial3D.new()
	sw_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sw_mat.albedo_color = Color(0.0, 0.95, 1.0, 0.9)
	sw_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shockwave.material = sw_mat
	world_root.add_child(shockwave)
	shockwave.global_position = Vector3(death_pos.x, global_position.y + 0.15, death_pos.z)

	var tw_sw: Tween = shockwave.create_tween()
	tw_sw.set_parallel(true)
	tw_sw.tween_property(shockwave, "scale", Vector3(6.5, 0.2, 6.5), 0.42).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw_sw.tween_property(sw_mat, "albedo_color:a", 0.0, 0.42)
	tw_sw.chain().tween_callback(shockwave.queue_free)

	# 4. Spawning flying debris meshes
	var debris: FlyingDebris = FlyingDebris.new()
	world_root.add_child(debris)
	debris.global_position = death_pos

	# 5. Punchy 3D explosion sound
	var sfx: AudioStreamPlayer3D = AudioStreamPlayer3D.new()
	sfx.stream = _get_explosion_sound()
	sfx.max_distance = 60.0
	sfx.unit_size = 14.0
	sfx.pitch_scale = randf_range(0.92, 1.08)
	world_root.add_child(sfx)
	sfx.global_position = death_pos
	sfx.play()
	get_tree().create_timer(0.65).timeout.connect(func():
		if is_instance_valid(sfx):
			sfx.queue_free()
	)

	# 6. Local player first-person fiery death flash
	if is_multiplayer_authority() and not is_bot and damage_overlay:
		if damage_tween and damage_tween.is_valid():
			damage_tween.kill()
		damage_overlay.color = Color(1.0, 0.25, 0.05, 0.55)
		damage_tween = create_tween()
		damage_tween.tween_property(damage_overlay, "color:a", 0.0, 0.5)

func heal(amount: int) -> void:
	health = mini(100, health + amount)
	# Subtle emerald green flash on HUD indicating medical pickup
	if is_multiplayer_authority() and not is_bot and damage_overlay:
		if damage_tween and damage_tween.is_valid():
			damage_tween.kill()
		damage_overlay.color = Color(0.0, 1.0, 0.4, 0.25)
		damage_tween = create_tween()
		damage_tween.tween_property(damage_overlay, "color:a", 0.0, 0.32).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

func _find_local_hud_player() -> Node:
	if is_multiplayer_authority() and not is_bot and leaderboard_vbox != null:
		return self
	var arena = get_parent()
	if not arena:
		return null
	var my_peer_id: int = multiplayer.get_unique_id() if (multiplayer and multiplayer.has_multiplayer_peer()) else 1
	var local_node = arena.get_node_or_null(str(my_peer_id))
	if local_node and local_node.get("leaderboard_vbox") != null:
		return local_node
	for child in arena.get_children():
		if child is CharacterBody3D and child.is_multiplayer_authority() and not bool(child.get("is_bot")):
			if child.get("leaderboard_vbox") != null:
				return child
	return null

func register_host_leaderboard() -> void:
	global_scores[1] = { "name": local_player_name, "frags": frags, "id": 1 }
	var arena = get_parent()
	if arena:
		for child in arena.get_children():
			if child is CharacterBody3D and bool(child.get("is_bot")):
				var b_id: int = child._get_player_id() if child.has_method("_get_player_id") else child.name.to_int()
				var b_name: String = str(child.get("local_player_name"))
				var b_frags: int = int(child.get("frags"))
				global_scores[b_id] = { "name": b_name, "frags": b_frags, "id": b_id }
	var local_p = _find_local_hud_player()
	if local_p and local_p.has_method("_update_leaderboard_display"):
		local_p._update_leaderboard_display()

@rpc("any_peer", "call_local")
func request_room_leaderboard(pid: int, p_name: String) -> void:
	var is_server: bool = multiplayer.is_server() if (multiplayer and multiplayer.has_multiplayer_peer()) else true
	if not is_server:
		return
	var p = _find_player_node(pid)
	if p:
		p.local_player_name = p_name
		p.frags = 0
	global_scores[pid] = { "name": p_name, "frags": 0, "id": pid }
	# Send full current room leaderboard to the new client
	sync_full_leaderboard.rpc_id(pid, global_scores)
	# Broadcast the new player entry to all peers in the room
	sync_score.rpc(pid, p_name, 0)
	var local_p = _find_local_hud_player()
	if local_p and local_p.has_method("_update_leaderboard_display"):
		local_p._update_leaderboard_display()

@rpc("any_peer", "call_local")
func sync_full_leaderboard(scores: Dictionary) -> void:
	global_scores.clear()
	for k in scores.keys():
		var pid: int = int(k)
		var entry: Dictionary = scores[k]
		entry["id"] = pid
		global_scores[pid] = entry
		var p = _find_player_node(pid)
		if p:
			p.local_player_name = str(entry.get("name", p.local_player_name))
			p.frags = int(entry.get("frags", p.frags))
	var local_p = _find_local_hud_player()
	if local_p and local_p.has_method("_update_leaderboard_display"):
		local_p._update_leaderboard_display()

@rpc("any_peer", "call_local")
func sync_score(pid: int, p_name: String, p_frags: int) -> void:
	global_scores[pid] = { "name": p_name, "frags": p_frags, "id": pid }
	var p = _find_player_node(pid)
	if p:
		p.local_player_name = p_name
		p.frags = p_frags
	var local_p = _find_local_hud_player()
	if local_p and local_p.has_method("_update_leaderboard_display"):
		local_p._update_leaderboard_display()

@rpc("any_peer", "call_local")
func sync_frag_awarded(new_frags: int) -> void:
	var local_p = _find_local_hud_player()
	if local_p:
		local_p.frags = new_frags

@rpc("any_peer", "call_local")
func report_kill(attacker_id: int, victim_id: int = 0) -> void:
	var is_server: bool = multiplayer.is_server() if (multiplayer and multiplayer.has_multiplayer_peer()) else true
	if not is_server:
		return
	if victim_id == 0:
		victim_id = _get_player_id()
	_server_award_frag(attacker_id, victim_id)

func _server_award_frag(attacker_id: int, victim_id: int = 0) -> void:
	if victim_id == 0:
		victim_id = _get_player_id()

	# Resolve victim name
	var v_node = _find_player_node(victim_id)
	var vname: String = "Player"
	if v_node and v_node.get("local_player_name") and str(v_node.get("local_player_name")).strip_edges() != "":
		vname = str(v_node.get("local_player_name"))
	elif global_scores.has(victim_id):
		vname = str(global_scores[victim_id].get("name", "Player"))

	# Resolve killer name
	var attacker_node = _find_player_node(attacker_id) if attacker_id != 0 else null
	var new_frags: int = 0
	var aname: String = "The Void"

	if attacker_id != 0 and attacker_id != victim_id:
		if attacker_node:
			attacker_node.frags += 1
			new_frags = attacker_node.frags
			aname = str(attacker_node.get("local_player_name"))
			if not aname or aname.strip_edges() == "":
				aname = "Player"
		elif global_scores.has(attacker_id):
			global_scores[attacker_id]["frags"] = int(global_scores[attacker_id].get("frags", 0)) + 1
			new_frags = global_scores[attacker_id]["frags"]
			aname = str(global_scores[attacker_id].get("name", "Player"))
		global_scores[attacker_id] = { "name": aname, "frags": new_frags, "id": attacker_id }

	var is_net: bool = multiplayer and multiplayer.has_multiplayer_peer()

	# Broadcast kill notification to everyone in the room
	if is_net:
		broadcast_kill_notice.rpc(attacker_id, aname, victim_id, vname)
	else:
		broadcast_kill_notice(attacker_id, aname, victim_id, vname)

	# If attacker scored against an opponent, update frags and check win condition
	if attacker_id != 0 and attacker_id != victim_id:
		if is_net:
			if attacker_id != 1 and attacker_id in multiplayer.get_peers():
				sync_frag_awarded.rpc_id(attacker_id, new_frags)
			sync_score.rpc(attacker_id, aname, new_frags)
		else:
			sync_score(attacker_id, aname, new_frags)

		# Check win condition (10 frags): announce winner to all and reset frags to zero
		if new_frags >= frags_to_win:
			var win_msg: String = "🏆 " + aname.to_upper() + " WINS THE MATCH! 🏆"
			if is_net:
				announce_winner.rpc(win_msg)
			else:
				announce_winner(win_msg)
			_server_reset_match_frags()

@rpc("any_peer", "call_local")
func broadcast_kill_notice(killer_id: int, killer_name: String, victim_id: int, victim_name: String) -> void:
	var local_p = _find_local_hud_player()
	if local_p and local_p.has_method("display_kill_notice"):
		local_p.display_kill_notice(killer_id, killer_name, victim_id, victim_name)

func display_kill_notice(killer_id: int, killer_name: String, victim_id: int, victim_name: String) -> void:
	var my_id: int = _get_player_id()

	# 1. Prominent death banner for the victim
	if my_id == victim_id:
		if death_banner and death_banner_label:
			if killer_id == 0 or killer_id == victim_id:
				death_banner_label.text = "💀 YOU FELL INTO THE VOID"
			else:
				death_banner_label.text = "💀 KILLED BY %s" % killer_name.to_upper()
			death_banner.visible = true

	# 2. Room-wide killfeed notification
	if killfeed_panel and killfeed_label:
		if killer_id == 0 or killer_id == victim_id:
			killfeed_label.text = "💀 %s fell into the void" % victim_name
			killfeed_label.add_theme_color_override("font_color", Color("#ffaa44"))
		elif my_id == killer_id:
			killfeed_label.text = "🎯 YOU FRAGGED %s!" % victim_name.to_upper()
			killfeed_label.add_theme_color_override("font_color", Color("#00ff66"))
		elif my_id == victim_id:
			killfeed_label.text = "💀 YOU WERE KILLED BY %s" % killer_name.to_upper()
			killfeed_label.add_theme_color_override("font_color", Color("#ff3355"))
		else:
			killfeed_label.text = "%s  ⚡ FRAGGED ⚡  %s" % [killer_name, victim_name]
			killfeed_label.add_theme_color_override("font_color", Color("#c8e8ff"))

		killfeed_panel.visible = true
		if killfeed_timer and killfeed_timer.is_valid():
			killfeed_timer.kill()
		killfeed_timer = create_tween()
		killfeed_timer.tween_interval(3.5)
		killfeed_timer.tween_callback(func():
			if killfeed_panel:
				killfeed_panel.visible = false
		)

func _server_reset_match_frags() -> void:
	var is_net: bool = multiplayer and multiplayer.has_multiplayer_peer()
	for pid in global_scores.keys():
		global_scores[pid]["frags"] = 0
		var p = _find_player_node(pid)
		if p:
			p.frags = 0
		if is_net:
			if pid != 1 and pid in multiplayer.get_peers():
				sync_frag_awarded.rpc_id(pid, 0)
			sync_score.rpc(pid, global_scores[pid]["name"], 0)
		else:
			sync_score(pid, global_scores[pid]["name"], 0)

@rpc("any_peer", "call_local")
func remove_player_score(pid: int) -> void:
	if global_scores.has(pid):
		global_scores.erase(pid)
	var local_p = _find_local_hud_player()
	if local_p and local_p.has_method("_update_leaderboard_display"):
		local_p._update_leaderboard_display()

@rpc("any_peer", "call_local")
func award_frag() -> void:
	if multiplayer and multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		report_kill.rpc_id(1, _get_player_id(), 0)
	else:
		_server_award_frag(_get_player_id(), 0)

@rpc("any_peer", "call_local")
func announce_winner(msg: String) -> void:
	var local_p = _find_local_hud_player()
	if local_p and local_p.has_method("display_winner_banner"):
		local_p.display_winner_banner(msg)

func display_winner_banner(msg: String) -> void:
	if win_title:
		win_title.text = msg
	if win_panel:
		win_panel.visible = true
		if win_timer and win_timer.is_valid():
			win_timer.kill()
		win_timer = create_tween()
		win_timer.tween_interval(5.0)
		win_timer.tween_callback(func():
			if win_panel:
				win_panel.visible = false
		)

func _update_leaderboard_display() -> void:
	if not leaderboard_vbox:
		return

	for child in leaderboard_vbox.get_children():
		leaderboard_vbox.remove_child(child)
		child.queue_free()

	var my_peer_id: int = multiplayer.get_unique_id() if multiplayer and multiplayer.has_multiplayer_peer() else 1
	if not global_scores.has(my_peer_id) and not is_bot:
		global_scores[my_peer_id] = { "name": local_player_name, "frags": frags, "id": my_peer_id }

	var sorted_list: Array = []
	for pid in global_scores.keys():
		var entry: Dictionary = global_scores[pid]
		if not entry.has("id"):
			entry["id"] = pid
		sorted_list.append(entry)

	sorted_list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var fa: int = int(a.get("frags", 0))
		var fb: int = int(b.get("frags", 0))
		if fa != fb:
			return fa > fb
		return int(a.get("id", 0)) < int(b.get("id", 0))
	)

	var rank: int = 1
	for entry in sorted_list:
		var pid: int = int(entry.get("id", 0))
		var pname: String = str(entry.get("name", "Unknown"))
		var pfrags: int = int(entry.get("frags", 0))

		var row: HBoxContainer = HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_BEGIN

		var rank_lbl: Label = Label.new()
		rank_lbl.custom_minimum_size = Vector2(28.0, 0.0)
		rank_lbl.text = "#%d" % rank
		rank_lbl.add_theme_font_size_override("font_size", 13)

		var name_lbl: Label = Label.new()
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.text = "[ID:%d] %s" % [pid, pname]
		name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_lbl.add_theme_font_size_override("font_size", 13)

		var frags_lbl: Label = Label.new()
		frags_lbl.text = "%d Frags" % pfrags
		frags_lbl.add_theme_font_size_override("font_size", 13)

		var row_color: Color = Color("#00ff88") if pid == my_peer_id else Color("#c8e8ff")
		if pid == my_peer_id:
			name_lbl.text += " (YOU)"
			rank_lbl.add_theme_color_override("font_color", Color("#ffd700"))
		else:
			rank_lbl.add_theme_color_override("font_color", Color("#00f0ff"))

		name_lbl.add_theme_color_override("font_color", row_color)
		frags_lbl.add_theme_color_override("font_color", row_color)

		row.add_child(rank_lbl)
		row.add_child(name_lbl)
		row.add_child(frags_lbl)
		leaderboard_vbox.add_child(row)
		rank += 1

func _respawn_random() -> void:
	var angle: float = randf() * TAU
	global_position = Vector3(cos(angle) * 16.0, 3.0, sin(angle) * 16.0)
	velocity = Vector3.ZERO

func _physics_process(delta: float) -> void:
	if not (multiplayer and multiplayer.has_multiplayer_peer()) or not is_multiplayer_authority():
		return

	if is_dying:
		velocity = Vector3.ZERO
		move_and_slide()
		return

	if is_bot:
		_bot_ai_process(delta)
		return

	is_grounded = is_on_floor()

	if not is_on_floor():
		velocity.y -= gravity * delta

	if Input.is_action_pressed("jump") and is_on_floor():
		velocity.y = JUMP_VELOCITY

	var input_dir: Vector2 = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction: Vector3 = (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()

	if is_on_floor():
		if direction != Vector3.ZERO:
			velocity.x = move_toward(velocity.x, direction.x * MAX_SPEED, ACCEL * MAX_SPEED * delta)
			velocity.z = move_toward(velocity.z, direction.z * MAX_SPEED, ACCEL * MAX_SPEED * delta)
		else:
			velocity.x = move_toward(velocity.x, 0.0, FRICTION * MAX_SPEED * delta)
			velocity.z = move_toward(velocity.z, 0.0, FRICTION * MAX_SPEED * delta)
	else:
		if direction != Vector3.ZERO:
			velocity.x = move_toward(velocity.x, direction.x * MAX_SPEED, AIR_ACCEL * MAX_SPEED * delta)
			velocity.z = move_toward(velocity.z, direction.z * MAX_SPEED, AIR_ACCEL * MAX_SPEED * delta)

	move_and_slide()

	# Instant death & respawn if a player falls off the Cyber-Arena into the void!
	if global_position.y < -15.0:
		take_damage(100, 0)

func _bot_ai_process(delta: float) -> void:
	is_grounded = is_on_floor()
	if not is_on_floor():
		velocity.y -= gravity * delta

	# 1. Exact same movement speed as human players
	var speed: float = MAX_SPEED

	# Keep existing difficulty-scaled aim, turn speed, fire rate, and target refresh
	var turn_speed: float = 1.8 + float(bot_difficulty) * 2.0
	var shoot_interval: float = maxf(0.38, 1.70 - float(bot_difficulty) * 0.26)
	var aim_jitter_mag: float = maxf(0.0, 0.18 - float(bot_difficulty) * 0.036)
	var target_update_interval: float = maxf(0.12, 0.90 - float(bot_difficulty) * 0.15)

	# 2. Target acquisition & refresh
	bot_target_update_timer -= delta
	if bot_target_update_timer <= 0.0 or not is_instance_valid(bot_target) or (bot_target is CharacterBody3D and bool(bot_target.get("is_dying"))):
		bot_target_update_timer = target_update_interval
		bot_target = _bot_find_best_target()

	# 3. Determine Goal Destination (Combat Target, Low-Health Medkit, or Patrol Roaming)
	var has_target: bool = is_instance_valid(bot_target)
	var destination: Vector3 = Vector3.ZERO
	var dist_to_target: float = 999.0
	var is_combat_target: bool = false

	if has_target:
		destination = bot_target.global_position
		dist_to_target = global_position.distance_to(destination)
		is_combat_target = (bot_target is CharacterBody3D and not bool(bot_target.get("is_dying")))

	# If no opponent target or target is invalid/dead, roam across arena patrol points!
	if not has_target or not is_combat_target:
		bot_patrol_timer -= delta
		var dist_to_patrol: float = global_position.distance_to(bot_patrol_target) if bot_patrol_target != Vector3.ZERO else 0.0
		if bot_patrol_target == Vector3.ZERO or dist_to_patrol < 2.5 or bot_patrol_timer <= 0.0:
			var idx: int = randi() % ARENA_PATROL_POINTS.size()
			var new_pt: Vector3 = ARENA_PATROL_POINTS[idx]
			if new_pt.distance_to(bot_patrol_target) < 2.0 and ARENA_PATROL_POINTS.size() > 1:
				new_pt = ARENA_PATROL_POINTS[(idx + 1) % ARENA_PATROL_POINTS.size()]
			bot_patrol_target = new_pt
			bot_patrol_timer = randf_range(5.0, 8.5)
		destination = bot_patrol_target

	# 4. Pathfinding: NavigationAgent3D with clean interval updates & direct fallback
	bot_nav_update_timer -= delta
	if nav_agent and (bot_nav_update_timer <= 0.0 or destination.distance_squared_to(bot_last_nav_target) > 2.25):
		nav_agent.target_position = destination
		bot_last_nav_target = destination
		bot_nav_update_timer = 0.25 # Clean 4Hz path updates without thrashing NavigationServer

	var move_dir: Vector3 = Vector3.ZERO
	if nav_agent:
		var next_path: Vector3 = nav_agent.get_next_path_position()
		var to_path: Vector3 = next_path - global_position
		to_path.y = 0.0
		if to_path.length() > 0.35:
			move_dir = to_path.normalized()

	# Robust fallback: steer directly towards destination if path point is near or awaiting nav update
	if move_dir == Vector3.ZERO:
		var to_dest: Vector3 = destination - global_position
		to_dest.y = 0.0
		if to_dest.length() > 0.4:
			move_dir = to_dest.normalized()

	# 5. Combat Engagement Maneuvers (Circle-Strafing, Spacing & Dodging within 20m)
	if has_target and is_combat_target and dist_to_target <= 20.0:
		bot_strafe_timer -= delta
		if bot_strafe_timer <= 0.0:
			bot_strafe_dir = -bot_strafe_dir
			bot_strafe_timer = randf_range(0.9, 2.2)

		var to_t_flat: Vector3 = (destination - global_position)
		to_t_flat.y = 0.0
		var t_dir: Vector3 = to_t_flat.normalized() if to_t_flat.length() > 0.1 else -transform.basis.z
		var strafe_vec: Vector3 = Vector3(-t_dir.z, 0.0, t_dir.x) * bot_strafe_dir

		if dist_to_target < 7.0:
			# Too close: backpedal while strafing
			move_dir = (-t_dir * 0.45 + strafe_vec * 0.55).normalized()
		elif dist_to_target > 14.0:
			# Advance into comfortable combat range while strafing
			move_dir = (t_dir * 0.60 + strafe_vec * 0.40).normalized()
		else:
			# Mid-range: agile circle-strafing
			move_dir = (strafe_vec * 0.85 + t_dir * randf_range(-0.15, 0.15)).normalized()

	# 6. Stuck-Detection & Obstacle Clearance
	bot_stuck_sample_timer += delta
	if bot_stuck_sample_timer >= 0.35:
		var dist_moved: float = global_position.distance_to(bot_stuck_sample_pos)
		bot_stuck_sample_pos = global_position
		bot_stuck_sample_timer = 0.0

		var h_vel_len: float = Vector2(velocity.x, velocity.z).length()
		# If bot has move intent or velocity, but moved less than 0.35m over 0.35s window:
		if (move_dir != Vector3.ZERO or h_vel_len > 1.2) and dist_moved < 0.35:
			# Force immediate path recalculation
			bot_last_nav_target = Vector3.INF
			bot_nav_update_timer = 0.0
			bot_patrol_target = Vector3.ZERO

			# Trigger evasion lateral step and jump to clear obstruction
			bot_strafe_dir = -bot_strafe_dir
			var evade_dir: Vector3 = move_dir if move_dir != Vector3.ZERO else -transform.basis.z
			var evade_lateral: Vector3 = Vector3(-evade_dir.z, 0.0, evade_dir.x) * bot_strafe_dir * MAX_SPEED
			if evade_lateral.length_squared() > 0.01:
				velocity.x = evade_lateral.x
				velocity.z = evade_lateral.z
			if is_on_floor() or absf(velocity.y) < 1.0:
				velocity.y = JUMP_VELOCITY * 0.95

	if is_on_floor() and is_on_wall():
		var wall_n: Vector3 = get_wall_normal()
		if wall_n.length_squared() > 0.01:
			var deflected: Vector3 = move_dir.slide(wall_n.normalized())
			if deflected.length() > 0.1:
				move_dir = deflected.normalized()
			else:
				move_dir = wall_n.normalized()

	# 7. Humanistic Jumping (Only when already moving forward, avoiding standing-in-place jumps)
	bot_jump_timer -= delta
	if is_on_floor() and move_dir != Vector3.ZERO:
		var horiz_vel_len: float = Vector2(velocity.x, velocity.z).length()
		# Hurdle over walls/obstacles or dynamic bunny-hop during combat
		if is_on_wall() and horiz_vel_len > 1.0:
			velocity.y = JUMP_VELOCITY
			bot_jump_timer = randf_range(1.2, 2.5)
		elif bot_jump_timer <= 0.0 and has_target and is_combat_target and dist_to_target < 18.0:
			if randf() < 0.02:
				velocity.y = JUMP_VELOCITY
				bot_jump_timer = randf_range(2.0, 4.0)

	# 8. Apply Horizontal Velocity (Exact same acceleration, friction, and speed as human players)
	if is_on_floor():
		if move_dir != Vector3.ZERO:
			velocity.x = move_toward(velocity.x, move_dir.x * MAX_SPEED, ACCEL * MAX_SPEED * delta)
			velocity.z = move_toward(velocity.z, move_dir.z * MAX_SPEED, ACCEL * MAX_SPEED * delta)
		else:
			velocity.x = move_toward(velocity.x, 0.0, FRICTION * MAX_SPEED * delta)
			velocity.z = move_toward(velocity.z, 0.0, FRICTION * MAX_SPEED * delta)
	else:
		if move_dir != Vector3.ZERO:
			velocity.x = move_toward(velocity.x, move_dir.x * MAX_SPEED, AIR_ACCEL * MAX_SPEED * delta)
			velocity.z = move_toward(velocity.z, move_dir.z * MAX_SPEED, AIR_ACCEL * MAX_SPEED * delta)

	# 9. Body Facing & Head Aiming
	if has_target and is_combat_target:
		# Update aim jitter
		var to_target: Vector3 = (destination + Vector3(0.0, 0.9, 0.0)) - (global_position + Vector3(0.0, 0.9, 0.0))
		var horiz_dist: float = Vector2(to_target.x, to_target.z).length()

		bot_aim_recalc_timer -= delta
		if bot_aim_recalc_timer <= 0.0:
			bot_aim_recalc_timer = randf_range(0.2, 0.45)
			if aim_jitter_mag > 0.001:
				bot_aim_offset = Vector3(
					randf_range(-1.0, 1.0),
					randf_range(-0.5, 0.5),
					randf_range(-1.0, 1.0)
				).normalized() * (aim_jitter_mag * minf(horiz_dist, 25.0))
			else:
				bot_aim_offset = Vector3.ZERO

		var aim_point: Vector3 = (destination + Vector3(0.0, 0.9, 0.0)) + bot_aim_offset
		var to_aim: Vector3 = aim_point - (global_position + Vector3(0.0, 0.9, 0.0))

		# Turn body Y smoothly towards aim point
		var target_y_rot: float = atan2(-to_aim.x, -to_aim.z)
		rotation.y = rotate_toward(rotation.y, target_y_rot, turn_speed * delta)

		# Pitch head X smoothly towards target
		var aim_h_dist: float = Vector2(to_aim.x, to_aim.z).length()
		var target_pitch: float = clampf(atan2(to_aim.y, maxf(aim_h_dist, 0.1)), deg_to_rad(-70), deg_to_rad(70))
		head.rotation.x = rotate_toward(head.rotation.x, target_pitch, turn_speed * delta)

		# Weapon firing check: bot shoots if aimed close to target and cooldown ready
		var forward_flat: Vector3 = -transform.basis.z
		var to_target_flat: Vector3 = Vector3(to_aim.x, 0.0, to_aim.z).normalized()
		var aim_dot: float = forward_flat.dot(to_target_flat)

		bot_shoot_cooldown -= delta
		if aim_dot > 0.82 and dist_to_target < 45.0:
			if bot_shoot_cooldown <= 0.0:
				bot_shoot_cooldown = shoot_interval * randf_range(0.9, 1.1)
				_bot_shoot(aim_point)
	else:
		# When roaming without combat target, orient smoothly in the direction of travel!
		if move_dir != Vector3.ZERO:
			var target_yaw: float = atan2(-move_dir.x, -move_dir.z)
			rotation.y = rotate_toward(rotation.y, target_yaw, 4.0 * delta)
		head.rotation.x = rotate_toward(head.rotation.x, 0.0, 3.0 * delta)

	move_and_slide()

	if global_position.y < -15.0:
		take_damage(100, 0)

func _bot_find_best_target() -> Node3D:
	var arena: Node = get_parent()
	if not arena:
		return null

	# Low-health tactic: seek active medkit if HP < 40
	if health < 40 and "active_medkits" in arena:
		var medkits_dict: Dictionary = arena.active_medkits
		var closest_medkit: Node3D = null
		var min_medkit_dist: float = 999.0
		for mid in medkits_dict.keys():
			var m_info: Dictionary = medkits_dict[mid]
			var vis: Node3D = m_info.get("visuals")
			var area: Area3D = m_info.get("area")
			if is_instance_valid(vis) and vis.visible and is_instance_valid(area):
				var d: float = global_position.distance_to(area.global_position)
				if d < min_medkit_dist:
					min_medkit_dist = d
					closest_medkit = area
		if closest_medkit:
			return closest_medkit

	# Opponent targeting (human or other bots)
	var candidates: Array = get_tree().get_nodes_in_group("players")
	var best_target: Node3D = null
	var min_dist: float = 99999.0

	for c in candidates:
		if c == self:
			continue
		if c is CharacterBody3D:
			if bool(c.get("is_dying")):
				continue
			var d: float = global_position.distance_to(c.global_position)
			var score_dist: float = d * (0.85 if not bool(c.get("is_bot")) else 1.0)
			if score_dist < min_dist:
				min_dist = score_dist
				best_target = c

	return best_target

func _bot_shoot(aim_target_pos: Vector3) -> void:
	if is_dying:
		return

	var start_pos: Vector3 = get_muzzle_position()
	var aim_dir: Vector3 = (aim_target_pos - start_pos).normalized()
	var max_end: Vector3 = start_pos + aim_dir * 100.0
	var end_pos: Vector3 = max_end

	var space_state = get_world_3d().direct_space_state
	var query = PhysicsRayQueryParameters3D.create(start_pos, max_end)
	query.exclude = [self]
	var result = space_state.intersect_ray(query)

	var my_bot_id: int = _get_player_id()

	if result:
		end_pos = result.position
		var hit_collider = result.collider
		if hit_collider and hit_collider.has_method("take_damage"):
			var target_node: Node = hit_collider as Node
			var target_auth: int = target_node.get_multiplayer_authority()
			if multiplayer and multiplayer.has_multiplayer_peer():
				target_node.take_damage.rpc_id(target_auth, 35, my_bot_id)
			else:
				target_node.take_damage(35, my_bot_id)

	# Synchronize laser beam across all connected LAN players
	if multiplayer and multiplayer.has_multiplayer_peer():
		spawn_laser_beam.rpc(start_pos, end_pos)
	else:
		spawn_laser_beam(start_pos, end_pos)

	world_gun_recoil = 0.08

class FlyingDebris extends Node3D:
	var pieces: Array = []
	var lifetime: float = 0.55
	var elapsed: float = 0.0

	func _init() -> void:
		var debris_colors = [
			Color(0.18, 0.20, 0.24), # Cyber metal
			Color(0.0, 0.9, 1.0),    # Neon Cyan
			Color(1.0, 0.42, 0.0),   # Neon Orange
			Color(0.85, 0.88, 0.92)  # High-tech alloy
		]
		for i in range(14):
			var box = CSGBox3D.new()
			var sz = randf_range(0.14, 0.28)
			box.size = Vector3(sz, sz, sz)
			var mat = StandardMaterial3D.new()
			var col = debris_colors[randi() % debris_colors.size()]
			mat.albedo_color = col
			if col.r > 0.5 or col.b > 0.5:
				mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			box.material = mat
			add_child(box)

			var vel = Vector3(
				randf_range(-6.5, 6.5),
				randf_range(4.0, 9.5),
				randf_range(-6.5, 6.5)
			)
			var rot_v = Vector3(
				randf_range(-8.0, 8.0),
				randf_range(-8.0, 8.0),
				randf_range(-8.0, 8.0)
			)
			pieces.append({
				"node": box,
				"vel": vel,
				"rot_v": rot_v
			})

	func _process(delta: float) -> void:
		elapsed += delta
		var progress: float = elapsed / lifetime
		if progress >= 1.0:
			queue_free()
			return

		var current_scale: float = clampf(1.0 - progress, 0.01, 1.0)
		for p in pieces:
			var node: CSGBox3D = p["node"]
			if is_instance_valid(node):
				p["vel"].y -= 22.0 * delta
				node.position += p["vel"] * delta
				node.rotation += p["rot_v"] * delta
				node.scale = Vector3.ONE * current_scale
