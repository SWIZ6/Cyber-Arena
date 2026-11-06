extends Node3D

const PORT = 9999
const MAX_PLAYERS = 4
const PlayerScript = preload("res://player.gd")

@export var player_scene: PackedScene = preload("res://player.tscn")

@onready var lobby_ui: CanvasLayer = $LobbyUI
@onready var menu_camera: Camera3D = $MenuCamera if has_node("MenuCamera") else null

@onready var host_button: Button = lobby_ui.find_child("HostButton", true, false)
@onready var join_button: Button = lobby_ui.find_child("JoinButton", true, false)
@onready var ip_input: LineEdit = lobby_ui.find_child("IPInput", true, false)
@onready var name_input: LineEdit = lobby_ui.find_child("NameInput", true, false)
@onready var exit_button: Button = lobby_ui.find_child("ExitButton", true, false)

var typed_player_name: String = "CyberPlayer"
var status_label: Label
var lan_info_label: Label
var bot_config_panel: PanelContainer
var bot_count_selector: OptionButton
var bot_diff_selector: OptionButton
var bot_count: int = 2
var bot_difficulty: int = 3
var medkit_time: float = 0.0
var active_medkits: Dictionary = {}
var _medkit_wav: AudioStreamWAV = null

func _ready() -> void:
	PlayerScript.reset_room_leaderboard()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if menu_camera:
		menu_camera.current = true

	# Listen for when local player node is actually spawned before disabling menu camera
	child_entered_tree.connect(_on_child_entered)

	if host_button:
		host_button.pressed.connect(_on_host_pressed)
	if join_button:
		join_button.pressed.connect(_on_join_pressed)
	if exit_button:
		exit_button.pressed.connect(func(): get_tree().quit())

	multiplayer.server_disconnected.connect(_on_server_disconnected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.connected_to_server.connect(_on_connected_to_server)

	if name_input and name_input.text in ["", "Enter a name"]:
		name_input.text = "Player_" + str(randi() % 900 + 100)

	_setup_lobby_labels()
	_build_cyber_arena()

func _setup_lobby_labels() -> void:
	if not lobby_ui:
		return

	var my_ip = _get_best_lan_ip()

	lan_info_label = Label.new()
	lan_info_label.name = "LANInfoLabel"
	lan_info_label.position = Vector2(55, 45)
	lan_info_label.text = "Your LAN IP: %s (Port %d)" % [my_ip, PORT]
	lan_info_label.add_theme_font_size_override("font_size", 16)
	lan_info_label.add_theme_color_override("font_color", Color("#00f0ff"))
	lobby_ui.add_child(lan_info_label)

	status_label = Label.new()
	status_label.name = "StatusLabel"
	status_label.position = Vector2(55, 330)
	status_label.text = "Ready to play! Host or enter Host's IP to Join."
	status_label.add_theme_font_size_override("font_size", 15)
	status_label.add_theme_color_override("font_color", Color("#00ff66"))
	lobby_ui.add_child(status_label)

	# Host Lobby Bot Configuration UI
	bot_config_panel = PanelContainer.new()
	bot_config_panel.name = "BotConfigPanel"
	bot_config_panel.position = Vector2(285, 75)
	bot_config_panel.custom_minimum_size = Vector2(265, 195)

	var panel_style: StyleBoxFlat = StyleBoxFlat.new()
	panel_style.bg_color = Color(0.04, 0.07, 0.13, 0.88)
	panel_style.border_color = Color(0.0, 0.85, 1.0, 0.75)
	panel_style.border_width_left = 2
	panel_style.border_width_top = 2
	panel_style.border_width_right = 2
	panel_style.border_width_bottom = 2
	panel_style.corner_radius_top_left = 6
	panel_style.corner_radius_top_right = 6
	panel_style.corner_radius_bottom_left = 6
	panel_style.corner_radius_bottom_right = 6
	panel_style.content_margin_left = 12.0
	panel_style.content_margin_right = 12.0
	panel_style.content_margin_top = 10.0
	panel_style.content_margin_bottom = 10.0
	bot_config_panel.add_theme_stylebox_override("panel", panel_style)

	var bot_vbox: VBoxContainer = VBoxContainer.new()
	bot_vbox.add_theme_constant_override("separation", 6)
	bot_config_panel.add_child(bot_vbox)

	var bot_title: Label = Label.new()
	bot_title.text = "🤖 AI BOT CONFIG (HOST)"
	bot_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bot_title.add_theme_font_size_override("font_size", 13)
	bot_title.add_theme_color_override("font_color", Color("#00f0ff"))
	bot_vbox.add_child(bot_title)

	var bot_hsep: HSeparator = HSeparator.new()
	var sep_style: StyleBoxLine = StyleBoxLine.new()
	sep_style.color = Color(0.0, 0.85, 1.0, 0.35)
	bot_hsep.add_theme_stylebox_override("separator", sep_style)
	bot_vbox.add_child(bot_hsep)

	var cnt_label: Label = Label.new()
	cnt_label.text = "Bot Count:"
	cnt_label.add_theme_font_size_override("font_size", 12)
	cnt_label.add_theme_color_override("font_color", Color("#c8e8ff"))
	bot_vbox.add_child(cnt_label)

	bot_count_selector = OptionButton.new()
	bot_count_selector.name = "BotCountSelector"
	bot_count_selector.add_item("0 Bots (PvP Only)", 0)
	bot_count_selector.add_item("1 Bot", 1)
	bot_count_selector.add_item("2 Bots (Recommended)", 2)
	bot_count_selector.add_item("3 Bots", 3)
	bot_count_selector.add_item("4 Bots", 4)
	bot_count_selector.add_item("5 Bots", 5)
	bot_count_selector.selected = 2 # Default: 2 Bots
	bot_vbox.add_child(bot_count_selector)

	var diff_label: Label = Label.new()
	diff_label.text = "Difficulty Level:"
	diff_label.add_theme_font_size_override("font_size", 12)
	diff_label.add_theme_color_override("font_color", Color("#c8e8ff"))
	bot_vbox.add_child(diff_label)

	bot_diff_selector = OptionButton.new()
	bot_diff_selector.name = "BotDifficultySelector"
	bot_diff_selector.add_item("Level 1 - Easy", 1)
	bot_diff_selector.add_item("Level 2 - Medium", 2)
	bot_diff_selector.add_item("Level 3 - Hard (Default)", 3)
	bot_diff_selector.add_item("Level 4 - Expert", 4)
	bot_diff_selector.add_item("Level 5 - Godlike", 5)
	bot_diff_selector.selected = 2 # Default: Level 3 - Hard
	bot_vbox.add_child(bot_diff_selector)

	lobby_ui.add_child(bot_config_panel)

func _get_best_lan_ip() -> String:
	for ip in IP.get_local_addresses():
		if ip.begins_with("192.168.") or ip.begins_with("10."):
			return ip
		if ip.begins_with("172."):
			var parts = ip.split(".")
			if parts.size() >= 2:
				var second = parts[1].to_int()
				if second >= 16 and second <= 31:
					return ip
	return "127.0.0.1"

func _on_host_pressed() -> void:
	PlayerScript.reset_room_leaderboard()
	if name_input and name_input.text.strip_edges() != "":
		typed_player_name = name_input.text.strip_edges()
	elif typed_player_name.strip_edges() == "":
		typed_player_name = "CyberPlayer"
	if bot_count_selector:
		bot_count = bot_count_selector.get_selected_id()
	if bot_diff_selector:
		bot_difficulty = bot_diff_selector.get_selected_id()

	var server_peer = ENetMultiplayerPeer.new()
	var err = server_peer.create_server(PORT, MAX_PLAYERS)
	if err != OK:
		if status_label:
			status_label.text = "Failed to host on port %d (Error %d)" % [PORT, err]
			status_label.add_theme_color_override("font_color", Color.RED)
		return

	multiplayer.multiplayer_peer = server_peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)

	if status_label:
		status_label.text = "Hosting match! Waiting for LAN players..."
		status_label.add_theme_color_override("font_color", Color("#00ff66"))

	_start_game()

func _on_join_pressed() -> void:
	PlayerScript.reset_room_leaderboard()
	if name_input and name_input.text.strip_edges() != "":
		typed_player_name = name_input.text.strip_edges()
	elif typed_player_name.strip_edges() == "":
		typed_player_name = "CyberPlayer"
	var ip = ip_input.text.strip_edges() if ip_input and ip_input.text.strip_edges() != "" else "127.0.0.1"

	if status_label:
		if ip == "127.0.0.1":
			status_label.text = "Connecting to 127.0.0.1 (Note: for LAN, enter Host PC's IP address!)"
			status_label.add_theme_color_override("font_color", Color.YELLOW)
		else:
			status_label.text = "Connecting to %s:%d..." % [ip, PORT]
			status_label.add_theme_color_override("font_color", Color("#00f0ff"))

	var client_peer = ENetMultiplayerPeer.new()
	var err = client_peer.create_client(ip, PORT)
	if err != OK:
		if status_label:
			status_label.text = "Failed to initiate connection to %s (Error %d)" % [ip, err]
			status_label.add_theme_color_override("font_color", Color.RED)
		return

	multiplayer.multiplayer_peer = client_peer

func _on_connected_to_server() -> void:
	if status_label:
		status_label.text = "Connected! Spawning player into arena..."
		status_label.add_theme_color_override("font_color", Color("#00ff66"))
	# Keep menu_camera active until the local player node actually arrives in the tree!

func _on_connection_failed() -> void:
	PlayerScript.reset_room_leaderboard()
	multiplayer.multiplayer_peer = null
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if status_label:
		status_label.text = "Connection Failed! Check Host's LAN IP and Windows Firewall."
		status_label.add_theme_color_override("font_color", Color.RED)

func _on_child_entered(node: Node) -> void:
	# Only switch camera and hide lobby once our local player has entered the tree!
	var my_id: int = multiplayer.get_unique_id() if multiplayer and multiplayer.has_multiplayer_peer() else 1
	if node is CharacterBody3D and node.name == str(my_id):
		if lobby_ui:
			lobby_ui.visible = false
		if menu_camera:
			menu_camera.current = false
		if node.camera:
			node.camera.current = true
		node.local_player_name = typed_player_name
		if multiplayer and multiplayer.has_multiplayer_peer():
			if multiplayer.is_server():
				if node.has_method("register_host_leaderboard"):
					node.register_host_leaderboard()
			else:
				if node.has_method("request_room_leaderboard"):
					node.request_room_leaderboard.rpc_id(1, my_id, typed_player_name)
		else:
			if node.has_method("register_host_leaderboard"):
				node.register_host_leaderboard()

func _on_peer_connected(id: int) -> void:
	PlayerScript.global_scores[id] = { "name": "Player_" + str(id), "frags": 0, "id": id }
	_spawn_player(id)

func _on_peer_disconnected(id: int) -> void:
	if has_node(str(id)):
		get_node(str(id)).queue_free()
	PlayerScript.global_scores.erase(id)
	for child in get_children():
		if child.has_method("remove_player_score"):
			if multiplayer and multiplayer.has_multiplayer_peer():
				child.remove_player_score.rpc(id)
			else:
				child.remove_player_score(id)
			break

func _start_game() -> void:
	PlayerScript.reset_room_leaderboard()
	_spawn_player(1)
	for i in range(1, bot_count + 1):
		_spawn_bot(i, bot_difficulty)
	var host_p = get_node_or_null("1")
	if host_p and host_p.has_method("register_host_leaderboard"):
		host_p.register_host_leaderboard()

func _spawn_bot(bot_index: int, difficulty: int) -> void:
	var bot_name_str: String = "Bot_" + str(bot_index)
	if has_node(bot_name_str) or has_node(str(100 + bot_index)):
		return
	var bot: CharacterBody3D = player_scene.instantiate()
	bot.name = bot_name_str
	bot.is_bot = true
	bot.bot_difficulty = difficulty
	bot.local_player_name = "Bot-" + str(bot_index)
	add_child(bot, true)

func _spawn_player(id: int) -> void:
	if has_node(str(id)):
		return
	var p: CharacterBody3D = player_scene.instantiate()
	p.name = str(id)
	var my_id: int = multiplayer.get_unique_id() if multiplayer and multiplayer.has_multiplayer_peer() else 1
	if id == my_id:
		p.local_player_name = typed_player_name
	add_child(p, true)

func _on_server_disconnected() -> void:
	PlayerScript.reset_room_leaderboard()
	multiplayer.multiplayer_peer = null
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().reload_current_scene()

func _build_cyber_arena() -> void:
	var map = CSGCombiner3D.new()
	map.name = "GeneratedArena"
	map.use_collision = true
	add_child(map)

	var mat_dark = StandardMaterial3D.new()
	mat_dark.albedo_color = Color(0.12, 0.14, 0.18)
	mat_dark.metallic = 0.36
	mat_dark.roughness = 0.42

	var mat_neon_cyan = StandardMaterial3D.new()
	mat_neon_cyan.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_neon_cyan.albedo_color = Color(0.0, 0.85, 1.0)
	mat_neon_cyan.emission_enabled = true
	mat_neon_cyan.emission = Color(0.0, 0.85, 1.0)
	mat_neon_cyan.emission_energy_multiplier = 1.35

	var mat_neon_orange = StandardMaterial3D.new()
	mat_neon_orange.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat_neon_orange.albedo_color = Color(1.0, 0.35, 0.0)
	mat_neon_orange.emission_enabled = true
	mat_neon_orange.emission = Color(1.0, 0.35, 0.0)
	mat_neon_orange.emission_energy_multiplier = 1.35

	var main_floor = CSGCylinder3D.new()
	main_floor.radius = 28.0
	main_floor.height = 1.0
	main_floor.sides = 8
	main_floor.material = mat_dark
	map.add_child(main_floor)

	var outer_wall = CSGCylinder3D.new()
	outer_wall.radius = 28.0
	outer_wall.height = 10.0
	outer_wall.sides = 8
	outer_wall.position = Vector3(0, 5.0, 0)
	outer_wall.material = mat_dark
	map.add_child(outer_wall)

	var inner_carve = CSGCylinder3D.new()
	inner_carve.operation = CSGShape3D.OPERATION_SUBTRACTION
	inner_carve.radius = 26.5
	inner_carve.height = 12.0
	inner_carve.sides = 8
	outer_wall.add_child(inner_carve)

	var center_bunker = CSGBox3D.new()
	center_bunker.size = Vector3(12, 6, 12)
	center_bunker.position = Vector3(0, 3.5, 0)
	center_bunker.material = mat_dark
	map.add_child(center_bunker)

	var bunker_hollow = CSGBox3D.new()
	bunker_hollow.operation = CSGShape3D.OPERATION_SUBTRACTION
	bunker_hollow.size = Vector3(10, 5, 10)
	bunker_hollow.position = Vector3(0, -0.5, 0)
	center_bunker.add_child(bunker_hollow)

	var door_ns = CSGBox3D.new()
	door_ns.operation = CSGShape3D.OPERATION_SUBTRACTION
	door_ns.size = Vector3(4, 4, 14)
	door_ns.position = Vector3(0, -1.0, 0)
	center_bunker.add_child(door_ns)

	var door_ew = CSGBox3D.new()
	door_ew.operation = CSGShape3D.OPERATION_SUBTRACTION
	door_ew.size = Vector3(14, 4, 4)
	door_ew.position = Vector3(0, -1.0, 0)
	center_bunker.add_child(door_ew)

	var roof_trim = CSGBox3D.new()
	roof_trim.size = Vector3(12.4, 0.3, 12.4)
	roof_trim.position = Vector3(0, 6.5, 0)
	roof_trim.material = mat_neon_cyan
	map.add_child(roof_trim)

	var deck_coords = [
		Vector3(15, 0, 15),
		Vector3(-15, 0, 15),
		Vector3(15, 0, -15),
		Vector3(-15, 0, -15)
	]

	for pos in deck_coords:
		var deck = CSGBox3D.new()
		deck.size = Vector3(7, 0.6, 7)
		deck.position = Vector3(pos.x, 6.2, pos.z)
		deck.material = mat_dark
		map.add_child(deck)

		var pillar = CSGBox3D.new()
		pillar.size = Vector3(2.5, 6.0, 2.5)
		pillar.position = Vector3(pos.x, 3.0, pos.z)
		pillar.material = mat_neon_cyan
		map.add_child(pillar)

		_create_jump_pad(Vector3(pos.x * 0.65, 0.6, pos.z * 0.65), mat_neon_orange)

	# Navigation Region for AI Bots
	var nav_region: NavigationRegion3D = NavigationRegion3D.new()
	nav_region.name = "ArenaNavRegion"
	var nav_mesh: NavigationMesh = NavigationMesh.new()
	var floor_plane: PlaneMesh = PlaneMesh.new()
	floor_plane.size = Vector2(52.0, 52.0)
	floor_plane.subdivide_width = 8
	floor_plane.subdivide_depth = 8
	nav_mesh.create_from_mesh(floor_plane)
	nav_region.navigation_mesh = nav_mesh
	add_child(nav_region)

	# Quake-style Floating Medkits with 15s Cooldowns near major map structures (4 pillar bases + central bunker)
	var medkit_locations: Array[Vector3] = [
		Vector3(11.5, 0.9, 11.5),
		Vector3(-11.5, 0.9, 11.5),
		Vector3(11.5, 0.9, -11.5),
		Vector3(-11.5, 0.9, -11.5),
		Vector3(0.0, 0.9, 0.0)
	]
	for i in range(medkit_locations.size()):
		_create_medkit(medkit_locations[i], i)

func _process(delta: float) -> void:
	medkit_time += delta
	for mid in active_medkits.keys():
		var m: Dictionary = active_medkits[mid]
		var vis: Node3D = m.get("visuals")
		if is_instance_valid(vis) and vis.visible:
			vis.rotate_y(2.2 * delta)
			vis.position.y = 0.10 * sin(medkit_time * 3.0 + float(mid) * 1.4)

func _create_medkit(pos: Vector3, medkit_id: int) -> void:
	var area: Area3D = Area3D.new()
	area.name = "Medkit_" + str(medkit_id)
	area.position = pos
	add_child(area)

	var visuals: Node3D = Node3D.new()
	visuals.name = "Visuals"
	area.add_child(visuals)

	# Main retro sci-fi medical kit box
	var box: CSGBox3D = CSGBox3D.new()
	box.size = Vector3(0.55, 0.38, 0.38)
	var box_mat: StandardMaterial3D = StandardMaterial3D.new()
	box_mat.albedo_color = Color(0.85, 0.88, 0.92)
	box_mat.metallic = 0.3
	box_mat.roughness = 0.35
	box.material = box_mat
	visuals.add_child(box)

	# Glowing emerald green cross on top and sides
	var cross_mat: StandardMaterial3D = StandardMaterial3D.new()
	cross_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cross_mat.albedo_color = Color("#00ff66")
	cross_mat.emission_enabled = true
	cross_mat.emission = Color("#00ff66")
	cross_mat.emission_energy_multiplier = 1.3

	var cross_h: CSGBox3D = CSGBox3D.new()
	cross_h.size = Vector3(0.36, 0.12, 0.40)
	cross_h.material = cross_mat
	visuals.add_child(cross_h)

	var cross_v: CSGBox3D = CSGBox3D.new()
	cross_v.size = Vector3(0.12, 0.36, 0.40)
	cross_v.material = cross_mat
	visuals.add_child(cross_v)

	# Glowing neon green floating aura ring
	var aura_ring: CSGTorus3D = CSGTorus3D.new()
	aura_ring.inner_radius = 0.28
	aura_ring.outer_radius = 0.38
	aura_ring.sides = 12
	aura_ring.ring_sides = 6
	aura_ring.position = Vector3(0.0, -0.26, 0.0)
	var aura_mat: StandardMaterial3D = StandardMaterial3D.new()
	aura_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	aura_mat.albedo_color = Color("#00ff88")
	aura_mat.emission_enabled = true
	aura_mat.emission = Color("#00ff88")
	aura_mat.emission_energy_multiplier = 1.3
	aura_ring.material = aura_mat
	visuals.add_child(aura_ring)

	# Collision shape for pickup trigger
	var col: CollisionShape3D = CollisionShape3D.new()
	var sphere: SphereShape3D = SphereShape3D.new()
	sphere.radius = 1.15
	col.shape = sphere
	area.add_child(col)

	# 3D procedural audio for health pickup chime
	var sfx: AudioStreamPlayer3D = AudioStreamPlayer3D.new()
	sfx.stream = _get_medkit_sound()
	sfx.max_distance = 45.0
	sfx.unit_size = 10.0
	area.add_child(sfx)

	active_medkits[medkit_id] = {
		"area": area,
		"visuals": visuals,
		"col": col,
		"sfx": sfx,
		"base_y": pos.y
	}

	area.body_entered.connect(func(body: Node3D) -> void:
		if body is CharacterBody3D and body.is_multiplayer_authority():
			if "health" in body and int(body.health) < 100 and not bool(body.get("is_dying")):
				var body_id: int = body._get_player_id() if body.has_method("_get_player_id") else body.name.to_int()
				if multiplayer and multiplayer.has_multiplayer_peer():
					sync_medkit_pickup.rpc(medkit_id, body_id)
				else:
					sync_medkit_pickup(medkit_id, body_id)
	)

@rpc("any_peer", "call_local")
func sync_medkit_pickup(mid: int, target_id: int) -> void:
	if not active_medkits.has(mid):
		return
	var m: Dictionary = active_medkits[mid]
	if m.has("sfx") and m["sfx"]:
		m["sfx"].pitch_scale = randf_range(0.98, 1.05)
		m["sfx"].play()

	# Temporarily hide medkit and disable collision to trigger cooldown
	m["visuals"].visible = false
	m["col"].set_deferred("disabled", true)

	# Restore health for the player or bot who collected it
	var target_node: Node = get_node_or_null(str(target_id))
	if not target_node and target_id >= 100 and target_id <= 110:
		target_node = get_node_or_null("Bot_" + str(target_id - 100))
	if target_node and target_node.has_method("heal"):
		target_node.heal(35)

	# Automatically reactivate after 15 seconds
	get_tree().create_timer(15.0).timeout.connect(func() -> void:
		if is_instance_valid(m["visuals"]):
			m["visuals"].visible = true
		if is_instance_valid(m["col"]):
			m["col"].set_deferred("disabled", false)
	)

func _get_medkit_sound() -> AudioStreamWAV:
	if _medkit_wav != null:
		return _medkit_wav

	var mix_rate: int = 22050
	var duration: float = 0.28
	var num_samples: int = int(duration * float(mix_rate))
	var data: PackedByteArray = PackedByteArray()
	data.resize(num_samples * 2)

	var phase1: float = 0.0
	var phase2: float = 0.0
	for i in range(num_samples):
		var t: float = float(i) / float(num_samples)
		var freq: float = 523.25 if t < 0.5 else 783.99 # C5 rising to G5 harmonic chime
		phase1 += freq / float(mix_rate)
		phase2 += (freq * 2.0) / float(mix_rate)
		var env: float = pow(1.0 - t, 1.2) * minf(t * 30.0, 1.0)
		var sample: float = (sin(phase1 * TAU) * 0.7) + (sin(phase2 * TAU) * 0.2)
		var pcm_val: int = int(clampf(sample * env * 0.4, -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 2, pcm_val)

	_medkit_wav = AudioStreamWAV.new()
	_medkit_wav.format = AudioStreamWAV.FORMAT_16_BITS
	_medkit_wav.mix_rate = mix_rate
	_medkit_wav.stereo = false
	_medkit_wav.data = data
	return _medkit_wav

func _create_jump_pad(pos: Vector3, mat: StandardMaterial3D) -> void:
	var pad_area = Area3D.new()
	pad_area.position = pos
	add_child(pad_area)

	var pad_mesh = CSGCylinder3D.new()
	pad_mesh.radius = 1.6
	pad_mesh.height = 0.25
	pad_mesh.sides = 12
	pad_mesh.material = mat
	pad_area.add_child(pad_mesh)

	var col = CollisionShape3D.new()
	var shape = CylinderShape3D.new()
	shape.radius = 1.6
	shape.height = 0.8
	col.shape = shape
	pad_area.add_child(col)

	var pad_sfx = AudioStreamPlayer3D.new()
	pad_sfx.stream = _get_jump_pad_sound()
	pad_sfx.max_distance = 45.0
	pad_sfx.unit_size = 10.0
	pad_area.add_child(pad_sfx)

	pad_area.body_entered.connect(func(body: Node3D):
		if body is CharacterBody3D:
			body.velocity.y = 17.0
			pad_sfx.pitch_scale = randf_range(0.95, 1.05)
			pad_sfx.play()
	)

var _jump_pad_wav: AudioStreamWAV = null

func _get_jump_pad_sound() -> AudioStreamWAV:
	if _jump_pad_wav != null:
		return _jump_pad_wav

	var mix_rate := 22050
	var duration := 0.26
	var num_samples := int(duration * mix_rate)
	var data := PackedByteArray()
	data.resize(num_samples * 2)

	var phase := 0.0
	for i in range(num_samples):
		var t := float(i) / float(num_samples)
		var freq := lerpf(160.0, 920.0, pow(t, 0.55))
		phase += freq / float(mix_rate)

		var env := sin(t * PI) * pow(1.0 - t, 0.4)
		var sample := (sin(phase * TAU) * 0.7) + (sin(phase * TAU * 2.0) * 0.3)
		var pcm_val := int(clampf(sample * env * 0.45, -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 2, pcm_val)

	_jump_pad_wav = AudioStreamWAV.new()
	_jump_pad_wav.format = AudioStreamWAV.FORMAT_16_BITS
	_jump_pad_wav.mix_rate = mix_rate
	_jump_pad_wav.stereo = false
	_jump_pad_wav.data = data
	return _jump_pad_wav
