extends Control

const SAVE_PATH_NORMAL := "user://tank_clicker_save.json"
const SAVE_PATH_ECONOMIC := "user://tank_clicker_economic_save.json"
const TANKS_PATH := "res://data/tanks.json"
const CASES_PATH := "res://data/cases.json"
const LOCALIZATION_PATH := "res://locales/translations.json"
const SETTINGS_PATH := "user://tank_clicker_settings.cfg"
const LANGUAGE_CODES: Array[String] = ["en", "ru", "uk", "pl", "de", "fr"]
const LANGUAGE_LABELS: Array[String] = ["English", "Русский", "Українська", "Polski", "Deutsch", "Français"]
const RARITY_FILTERS: Array[String] = ["Все", "Обычный", "Редкий", "Мифический", "Легендарный", "Космический"]

# One unit of each currency is worth this many normal-mode coin equivalents.
# 200 Talers = 5 Crowns at the starting exchange rate (1 Crown = 40 Talers).
const CURRENCY_IDS: Array[String] = ["taler", "crown", "sterling", "dollar", "orbit"]
const CURRENCY_NAMES := {
	"taler": "Талер",
	"crown": "Крона",
	"sterling": "Стерлинг",
	"dollar": "Доллар",
	"orbit": "Орбит"
}
const CURRENCY_SYMBOLS := {
	"taler": "TLR",
	"crown": "CRN",
	"sterling": "STR",
	"dollar": "USD",
	"orbit": "ORB"
}
const CURRENCY_ANCHORS := {
	"taler": 1.0,
	"crown": 40.0,
	"sterling": 80.0,
	"dollar": 120.0,
	"orbit": 2000.0
}

var translations: Dictionary = {}
var current_language: String = "en"
var settings_return_to_game: bool = false
var reset_stage: int = 0
var reset_dialog: ConfirmationDialog

var tank_list: Array = []
var tank_by_id: Dictionary = {}
var case_list: Array = []
var inventory: Array[String] = []

var game_mode: String = "normal"
var game_started: bool = false
var coins: float = 0.0
var click_points: int = 0
var power_level: int = 0
var auto_unlocked: bool = false
var auto_speed_level: int = 0
var click_speed_level: int = 0
var income_level: int = 0

var currency_wallet: Dictionary = {}
var market_values: Dictionary = {}
var selected_currency: String = "taler"

var _last_manual_click_ms: int = -1000000
var _auto_accumulator: float = 0.0
var _income_accumulator: float = 0.0
var _ui_accumulator: float = 0.0
var _save_accumulator: float = 0.0
var _market_accumulator: float = 0.0
var _guard_timer: float = 0.0
var _current_filter: String = "Все"
var _rng := RandomNumberGenerator.new()

var active_screen: Control
var coins_label: Label
var click_points_label: Label
var click_power_label: Label
var passive_income_label: Label
var click_button: Button
var click_guard_label: Label
var conversion_input: LineEdit
var click_convert_button: Button
var currency_selector: OptionButton
var market_label: Label
var shop_filter: OptionButton
var shop_cases: VBoxContainer
var inventory_list: VBoxContainer
var inventory_summary: Label
var upgrade_controls: Dictionary = {}
var popup_dialog: AcceptDialog


func _ready() -> void:
	_rng.randomize()
	_load_localization()
	_load_game_data()
	_initialize_market()
	_show_main_menu()
	set_process(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED:
		_save_game()


func _process(delta: float) -> void:
	if not game_started:
		return

	if auto_unlocked:
		var interval := 1.0 / _get_auto_clicks_per_second()
		_auto_accumulator += delta
		var loops := 0
		while _auto_accumulator >= interval and loops < 24:
			_auto_accumulator -= interval
			_add_click_points(_get_click_value())
			loops += 1

	_income_accumulator += delta
	if _income_accumulator >= 1.0:
		var elapsed := _income_accumulator
		_income_accumulator = 0.0
		var per_second := _get_passive_income_per_second()
		if per_second > 0.0:
			_add_base_value(per_second * elapsed)

	if game_mode == "economic":
		_market_accumulator += delta
		while _market_accumulator >= 1.0:
			_market_accumulator -= 1.0
			_update_market_rates()

	if _guard_timer > 0.0:
		_guard_timer = maxf(0.0, _guard_timer - delta)
		if _guard_timer == 0.0 and is_instance_valid(click_guard_label):
			click_guard_label.text = _t("Защита от слишком частых кликов активна.")
			click_guard_label.add_theme_color_override("font_color", Color("#9eafc4"))

	_ui_accumulator += delta
	if _ui_accumulator >= 0.15:
		_ui_accumulator = 0.0
		_refresh_hud()

	_save_accumulator += delta
	if _save_accumulator >= 15.0:
		_save_accumulator = 0.0
		_save_game()


func _load_localization() -> void:
	var localization_file := FileAccess.open(LOCALIZATION_PATH, FileAccess.READ)
	if localization_file != null:
		var parsed = JSON.parse_string(localization_file.get_as_text())
		if parsed is Dictionary:
			translations = parsed
	var settings := ConfigFile.new()
	if settings.load(SETTINGS_PATH) == OK:
		var saved_language := str(settings.get_value("general", "language", "en"))
		if LANGUAGE_CODES.has(saved_language):
			current_language = saved_language


func _save_settings() -> void:
	var settings := ConfigFile.new()
	settings.set_value("general", "language", current_language)
	settings.save(SETTINGS_PATH)


func _t(source_text: String) -> String:
	var language_map: Dictionary = translations.get(source_text, {})
	return str(language_map.get(current_language, source_text))


func _localize_rarity(rarity: String) -> String:
	return _t(rarity)


func _localize_nation(nation: String) -> String:
	return _t(nation)


func _localize_case_description(description: String) -> String:
	return _t(description)


func _load_game_data() -> void:
	var tanks_file := FileAccess.open(TANKS_PATH, FileAccess.READ)
	if tanks_file != null:
		var parsed_tanks = JSON.parse_string(tanks_file.get_as_text())
		if parsed_tanks is Array:
			tank_list = parsed_tanks
			for tank in tank_list:
				if tank is Dictionary and tank.has("id"):
					tank_by_id[str(tank["id"])] = tank

	var cases_file := FileAccess.open(CASES_PATH, FileAccess.READ)
	if cases_file != null:
		var parsed_cases = JSON.parse_string(cases_file.get_as_text())
		if parsed_cases is Array:
			case_list = parsed_cases


func _initialize_market() -> void:
	currency_wallet.clear()
	market_values.clear()
	for currency_id in CURRENCY_IDS:
		currency_wallet[currency_id] = 0.0
		market_values[currency_id] = float(CURRENCY_ANCHORS[currency_id])


func _get_save_path() -> String:
	return SAVE_PATH_ECONOMIC if game_mode == "economic" else SAVE_PATH_NORMAL


func _load_save() -> void:
	var save_path := _get_save_path()
	if not FileAccess.file_exists(save_path):
		return
	var file := FileAccess.open(save_path, FileAccess.READ)
	if file == null:
		return
	var data = JSON.parse_string(file.get_as_text())
	if not data is Dictionary:
		return

	coins = maxf(0.0, float(data.get("coins", 0.0)))
	click_points = maxi(0, int(data.get("click_points", 0)))
	power_level = clampi(int(data.get("power_level", 0)), 0, 8)
	auto_unlocked = bool(data.get("auto_unlocked", false))
	auto_speed_level = clampi(int(data.get("auto_speed_level", 0)), 0, 20)
	click_speed_level = clampi(int(data.get("click_speed_level", 0)), 0, 12)
	income_level = clampi(int(data.get("income_level", 0)), 0, 20)
	inventory.clear()
	var saved_inventory = data.get("inventory", [])
	if saved_inventory is Array:
		for tank_id in saved_inventory:
			if tank_by_id.has(str(tank_id)):
				inventory.append(str(tank_id))

	if game_mode == "economic":
		var saved_wallet = data.get("currency_wallet", {})
		if saved_wallet is Dictionary:
			for currency_id in CURRENCY_IDS:
				currency_wallet[currency_id] = maxf(0.0, float(saved_wallet.get(currency_id, 0.0)))
		var saved_market = data.get("market_values", {})
		if saved_market is Dictionary:
			for currency_id in CURRENCY_IDS:
				var anchor := float(CURRENCY_ANCHORS[currency_id])
				market_values[currency_id] = clampf(float(saved_market.get(currency_id, anchor)), anchor * 0.65, anchor * 1.40)
		var saved_selected := str(data.get("selected_currency", "taler"))
		if CURRENCY_IDS.has(saved_selected):
			selected_currency = saved_selected


func _save_game() -> void:
	if not game_started:
		return
	var data := {
		"version": 2,
		"mode": game_mode,
		"coins": coins,
		"click_points": click_points,
		"power_level": power_level,
		"auto_unlocked": auto_unlocked,
		"auto_speed_level": auto_speed_level,
		"click_speed_level": click_speed_level,
		"income_level": income_level,
		"inventory": inventory
	}
	if game_mode == "economic":
		data["currency_wallet"] = currency_wallet
		data["market_values"] = market_values
		data["selected_currency"] = selected_currency
	var file := FileAccess.open(_get_save_path(), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(data, "\t"))


func _make_screen() -> Control:
	if is_instance_valid(active_screen):
		remove_child(active_screen)
		active_screen.queue_free()
	active_screen = Control.new()
	active_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(active_screen)
	var background := ColorRect.new()
	background.color = Color("#111722")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	active_screen.add_child(background)
	return active_screen


func _show_main_menu() -> void:
	game_started = false
	var screen := _make_screen()
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(460, 410)
	panel.add_theme_stylebox_override("panel", _panel_style(Color("#1a2432"), Color("#3b526d")))
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 16)
	panel.add_child(column)
	var title := _label("TANK CLICKER", 34, Color("#f0f5ff"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)
	var subtitle := _label("Кликай • собирай танки • строй свою экономику", 14, Color("#9eafc4"))
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(subtitle)
	var spacer := Control.new()
	spacer.custom_minimum_size.y = 10
	column.add_child(spacer)
	var play_button := _make_button("ИГРАТЬ", true)
	play_button.custom_minimum_size = Vector2(340, 58)
	play_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	play_button.pressed.connect(_show_mode_menu)
	column.add_child(play_button)
	var exit_button := _make_button("ВЫХОД", false)
	exit_button.custom_minimum_size = Vector2(340, 50)
	exit_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	exit_button.pressed.connect(func(): get_tree().quit())
	column.add_child(exit_button)
	var settings_button := _make_button("Настройки", false)
	settings_button.custom_minimum_size = Vector2(340, 46)
	settings_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	settings_button.pressed.connect(_show_settings)
	column.add_child(settings_button)
	var version_label := _label("GODOT 4 • 2D CLICKER", 11, Color("#71859e"))
	version_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(version_label)


func _show_mode_menu() -> void:
	var screen := _make_screen()
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(540, 420)
	panel.add_theme_stylebox_override("panel", _panel_style(Color("#1a2432"), Color("#3b526d")))
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 14)
	panel.add_child(column)
	var title := _label("ВЫБЕРИ РЕЖИМ", 27, Color("#f0f5ff"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)
	var subtitle := _label("Режимы имеют отдельные сохранения.", 13, Color("#9eafc4"))
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(subtitle)
	var normal_button := _make_button("ОБЫЧНЫЙ РЕЖИМ  •  РЕКОМЕНДОВАНО", true)
	normal_button.custom_minimum_size = Vector2(430, 62)
	normal_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	normal_button.pressed.connect(_start_game.bind("normal"))
	column.add_child(normal_button)
	var normal_info := _label("Одна валюта — монетки. Классический Tank Clicker.", 12, Color("#a9bad0"))
	normal_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(normal_info)
	var economic_button := _make_button("ЭКОНОМИЧЕСКИЙ РЕЖИМ", false)
	economic_button.custom_minimum_size = Vector2(430, 62)
	economic_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	economic_button.pressed.connect(_start_game.bind("economic"))
	column.add_child(economic_button)
	var economic_info := _label("Пять валют, плавающие курсы и общий рынок.", 12, Color("#a9bad0"))
	economic_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(economic_info)
	var back_button := _make_button("НАЗАД", false)
	back_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	back_button.pressed.connect(_show_main_menu)
	column.add_child(back_button)


func _start_game(mode: String) -> void:
	game_mode = mode
	_initialize_market()
	selected_currency = "taler"
	coins = 0.0
	click_points = 0
	power_level = 0
	auto_unlocked = false
	auto_speed_level = 0
	click_speed_level = 0
	income_level = 0
	inventory.clear()
	_load_save()
	game_started = true
	_auto_accumulator = 0.0
	_income_accumulator = 0.0
	_market_accumulator = 0.0
	_ui_accumulator = 0.0
	_save_accumulator = 0.0
	_last_manual_click_ms = -1000000
	_build_interface()
	_refresh_all()


func _return_to_menu() -> void:
	_save_game()
	game_started = false
	_show_main_menu()


func _show_settings() -> void:
	settings_return_to_game = game_started
	var screen := _make_screen()
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(600, 450)
	panel.add_theme_stylebox_override("panel", _panel_style(Color("#1a2432"), Color("#3b526d")))
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 15)
	panel.add_child(column)
	var title := _label("Настройки", 30, Color("#f0f5ff"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)
	var language_label := _label("Язык интерфейса", 17, Color("#d8e4f4"))
	column.add_child(language_label)
	var language_picker := OptionButton.new()
	language_picker.custom_minimum_size = Vector2(400, 44)
	language_picker.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	for language_name in LANGUAGE_LABELS:
		language_picker.add_item(language_name)
	language_picker.select(maxi(0, LANGUAGE_CODES.find(current_language)))
	language_picker.item_selected.connect(_on_language_selected)
	column.add_child(language_picker)
	var language_hint := _label("Выбери язык игры. Изменения применяются сразу.", 12, Color("#9eafc4"))
	language_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(language_hint)
	var divider := HSeparator.new()
	column.add_child(divider)
	var reset_button := _make_button("Сбросить все данные", false)
	reset_button.custom_minimum_size = Vector2(400, 54)
	reset_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	reset_button.pressed.connect(_begin_reset_confirmation)
	column.add_child(reset_button)
	var reset_hint := _label("Удалятся оба сохранения: все монеты, клики, улучшения и танки из инвентаря. Это действие нельзя отменить.", 12, Color("#e0a18d"))
	reset_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	reset_hint.custom_minimum_size.x = 480
	reset_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(reset_hint)
	var back_button := _make_button("НАЗАД", true)
	back_button.custom_minimum_size = Vector2(220, 48)
	back_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	back_button.pressed.connect(_leave_settings)
	column.add_child(back_button)
	popup_dialog = AcceptDialog.new()
	popup_dialog.title = "Tank Clicker"
	screen.add_child(popup_dialog)
	reset_dialog = ConfirmationDialog.new()
	reset_dialog.confirmed.connect(_on_reset_confirmation_confirmed)
	reset_dialog.canceled.connect(_on_reset_confirmation_cancelled)
	screen.add_child(reset_dialog)
	reset_dialog.get_ok_button().text = _t("ДА")
	reset_dialog.get_cancel_button().text = _t("НЕТ")


func _on_language_selected(index: int) -> void:
	if index < 0 or index >= LANGUAGE_CODES.size():
		return
	current_language = LANGUAGE_CODES[index]
	_save_settings()
	_show_settings()


func _leave_settings() -> void:
	if settings_return_to_game and game_started:
		_build_interface()
		_refresh_all()
	else:
		_show_main_menu()


func _begin_reset_confirmation() -> void:
	reset_stage = 0
	_prompt_reset_confirmation()


func _prompt_reset_confirmation() -> void:
	if not is_instance_valid(reset_dialog):
		return
	var warning_keys := ["Вы точно хотите сбросить всё?", "Нажмите Да чтобы продолжить.", "Еще раз."]
	reset_dialog.title = _t("Подтверждение сброса %d/3") % [reset_stage + 1]
	reset_dialog.dialog_text = _t(warning_keys[reset_stage])
	reset_dialog.get_ok_button().text = _t("ДА")
	reset_dialog.get_cancel_button().text = _t("НЕТ")
	reset_dialog.popup_centered(Vector2i(540, 220))


func _on_reset_confirmation_confirmed() -> void:
	if reset_stage < 2:
		reset_stage += 1
		call_deferred("_prompt_reset_confirmation")
	else:
		reset_stage = 0
		call_deferred("_perform_full_reset")


func _on_reset_confirmation_cancelled() -> void:
	reset_stage = 0


func _perform_full_reset() -> void:
	for save_path in [SAVE_PATH_NORMAL, SAVE_PATH_ECONOMIC]:
		if FileAccess.file_exists(save_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
	coins = 0.0
	click_points = 0
	power_level = 0
	auto_unlocked = false
	auto_speed_level = 0
	click_speed_level = 0
	income_level = 0
	inventory.clear()
	_initialize_market()
	selected_currency = "taler"
	_auto_accumulator = 0.0
	_income_accumulator = 0.0
	_market_accumulator = 0.0
	_save_accumulator = 0.0
	_show_notice(_t("Все данные сброшены."))


func _build_interface() -> void:
	var screen := _make_screen()
	var margins := MarginContainer.new()
	margins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margins.add_theme_constant_override("margin_left", 24)
	margins.add_theme_constant_override("margin_top", 18)
	margins.add_theme_constant_override("margin_right", 24)
	margins.add_theme_constant_override("margin_bottom", 18)
	screen.add_child(margins)

	var main_column := VBoxContainer.new()
	main_column.add_theme_constant_override("separation", 14)
	margins.add_child(main_column)

	var header := PanelContainer.new()
	header.add_theme_stylebox_override("panel", _panel_style(Color("#1a2432"), Color("#33465e")))
	main_column.add_child(header)
	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", 20)
	header.add_child(header_row)

	var title_column := VBoxContainer.new()
	title_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_row.add_child(title_column)
	title_column.add_child(_label("TANK CLICKER", 27, Color("#f0f5ff")))
	var mode_caption := _t("ОБЫЧНЫЙ РЕЖИМ") if game_mode == "normal" else _t("ЭКОНОМИЧЕСКИЙ РЕЖИМ")
	title_column.add_child(_label(_t("%s  •  КЛИКАЙ • ОТКРЫВАЙ КЕЙСЫ • СОБИРАЙ ТАНКИ") % mode_caption, 12, Color("#9eafc4")))

	var wallet := VBoxContainer.new()
	wallet.add_theme_constant_override("separation", 4)
	header_row.add_child(wallet)
	coins_label = _label("Баланс: 0", 19, Color("#ffd36e"))
	coins_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	wallet.add_child(coins_label)
	click_points_label = _label("Клики в запасе: 0", 14, Color("#b9d4ff"))
	click_points_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	wallet.add_child(click_points_label)
	passive_income_label = _label("Доход танков: 0/сек", 12, Color("#8fe0b0"))
	passive_income_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	wallet.add_child(passive_income_label)
	var settings_button := _make_button("Настройки", false)
	settings_button.custom_minimum_size = Vector2(126, 42)
	settings_button.pressed.connect(_show_settings)
	header_row.add_child(settings_button)
	var menu_button := _make_button("В МЕНЮ", false)
	menu_button.custom_minimum_size = Vector2(104, 42)
	menu_button.pressed.connect(_return_to_menu)
	header_row.add_child(menu_button)

	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_theme_stylebox_override("panel", _panel_style(Color("#151e2a"), Color("#2c3c51")))
	main_column.add_child(tabs)

	_build_clicker_tab(tabs)
	_build_upgrades_tab(tabs)
	_build_shop_tab(tabs)
	_build_inventory_tab(tabs)

	popup_dialog = AcceptDialog.new()
	popup_dialog.title = "Tank Clicker"
	screen.add_child(popup_dialog)


func _build_clicker_tab(tabs: TabContainer) -> void:
	var page := VBoxContainer.new()
	page.name = _t("Полигон")
	page.add_theme_constant_override("separation", 10)
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_child(page)

	var intro := _label("Нажимай на кнопку, копи клики и сам конвертируй их в валюту: 10 кликов = 1 монетный эквивалент.", 14, Color("#c7d4e7"))
	page.add_child(intro)
	var center := CenterContainer.new()
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(center)
	var stack := VBoxContainer.new()
	stack.custom_minimum_size = Vector2(420, 190)
	stack.add_theme_constant_override("separation", 10)
	center.add_child(stack)

	click_button = Button.new()
	click_button.text = _t("НАЖАТЬ!")
	click_button.custom_minimum_size = Vector2(420, 132)
	click_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	click_button.add_theme_font_size_override("font_size", 34)
	click_button.add_theme_color_override("font_color", Color("#f7fbff"))
	click_button.add_theme_stylebox_override("normal", _button_style(Color("#256b9f"), Color("#2f8cc8")))
	click_button.add_theme_stylebox_override("hover", _button_style(Color("#2d83ba"), Color("#58b5ea")))
	click_button.add_theme_stylebox_override("pressed", _button_style(Color("#174c73"), Color("#256b9f")))
	click_button.pressed.connect(_on_manual_click)
	stack.add_child(click_button)

	click_power_label = _label("Сила клика: x1", 15, Color("#9ecbff"))
	click_power_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(click_power_label)

	click_guard_label = _label("Защита от слишком частых кликов активна.", 12, Color("#9eafc4"))
	click_guard_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(click_guard_label)

	var converter_panel := PanelContainer.new()
	converter_panel.add_theme_stylebox_override("panel", _panel_style(Color("#1a2635"), Color("#34475e")))
	page.add_child(converter_panel)
	var converter_column := VBoxContainer.new()
	converter_column.add_theme_constant_override("separation", 8)
	converter_panel.add_child(converter_column)
	var converter_row := HBoxContainer.new()
	converter_row.add_theme_constant_override("separation", 10)
	converter_column.add_child(converter_row)
	var converter_text := _label("КОНВЕРТАЦИЯ КЛИКОВ  •  10 кликов = 1 экв.", 14, Color("#d8e4f4"))
	converter_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	converter_row.add_child(converter_text)
	currency_selector = OptionButton.new()
	currency_selector.custom_minimum_size = Vector2(150, 40)
	for currency_id in CURRENCY_IDS:
		currency_selector.add_item("%s (%s)" % [_t(CURRENCY_NAMES[currency_id]), CURRENCY_SYMBOLS[currency_id]])
	currency_selector.select(maxi(0, CURRENCY_IDS.find(selected_currency)))
	currency_selector.visible = game_mode == "economic"
	currency_selector.item_selected.connect(_on_currency_selected)
	converter_row.add_child(currency_selector)
	click_convert_button = _make_button("Конвертировать клики", true)
	click_convert_button.custom_minimum_size = Vector2(230, 44)
	click_convert_button.pressed.connect(_convert_clicks_to_currency)
	converter_row.add_child(click_convert_button)

	market_label = _label("", 11, Color("#91b5d9"))
	market_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	market_label.visible = game_mode == "economic"
	converter_column.add_child(market_label)

	var reverse_panel := PanelContainer.new()
	reverse_panel.add_theme_stylebox_override("panel", _panel_style(Color("#172230"), Color("#34475e")))
	page.add_child(reverse_panel)
	var reverse_row := HBoxContainer.new()
	reverse_row.add_theme_constant_override("separation", 10)
	reverse_panel.add_child(reverse_row)
	var reverse_text := _label("Обратный обмен: эквивалент монет в клики", 13, Color("#c0cee0"))
	reverse_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reverse_row.add_child(reverse_text)
	conversion_input = LineEdit.new()
	conversion_input.placeholder_text = _t("Сумма экв.")
	conversion_input.custom_minimum_size = Vector2(130, 40)
	conversion_input.max_length = 12
	reverse_row.add_child(conversion_input)
	var reverse_button := _make_button("Купить клики", false)
	reverse_button.pressed.connect(_convert_currency_to_clicks)
	reverse_row.add_child(reverse_button)


func _build_upgrades_tab(tabs: TabContainer) -> void:
	var page := ScrollContainer.new()
	page.name = _t("Улучшения")
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_child(page)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 10)
	page.add_child(column)
	column.add_child(_label("Покупай апгрейды за валюту. В экономическом режиме цены указаны в монетном эквиваленте.", 14, Color("#bdcce0")))

	_add_upgrade_card(column, "power", "Усиление клика", "Каждый уровень удваивает количество кликов за одно нажатие.")
	_add_upgrade_card(column, "auto", "Автокликер", "Открывает автоматическое начисление кликов: 1 клик в секунду.")
	_add_upgrade_card(column, "auto_speed", "Скорость автокликера", "Каждый уровень добавляет +1 автоматический клик в секунду.")
	_add_upgrade_card(column, "click_speed", "Скорость ручного клика", "Повышает допустимый лимит кликов в секунду и защиту от спама.")
	_add_upgrade_card(column, "income", "Ускоритель производства", "Увеличивает доход всех танков на +50% за уровень.")


func _add_upgrade_card(parent: VBoxContainer, key: String, title_text: String, description_text: String) -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _panel_style(Color("#1b2736"), Color("#33475e")))
	parent.add_child(panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	panel.add_child(row)
	var text_column := VBoxContainer.new()
	text_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text_column)
	text_column.add_child(_label(title_text, 18, Color("#f0f5ff")))
	var description_label := _label(description_text, 13, Color("#a9bad0"))
	description_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_column.add_child(description_label)
	var info_label := _label("", 13, Color("#91c7ff"))
	text_column.add_child(info_label)
	var buy_button := _make_button("Купить", true)
	buy_button.custom_minimum_size = Vector2(180, 54)
	buy_button.pressed.connect(_buy_upgrade.bind(key))
	row.add_child(buy_button)
	upgrade_controls[key] = {"info": info_label, "button": buy_button}


func _build_shop_tab(tabs: TabContainer) -> void:
	var page := VBoxContainer.new()
	page.name = _t("Магазин")
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 10)
	tabs.add_child(page)
	var top := HBoxContainer.new()
	page.add_child(top)
	top.add_child(_label("КЕЙСЫ", 20, Color("#f0f5ff")))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)
	top.add_child(_label("Фильтр редкости:", 14, Color("#b8c8dc")))
	shop_filter = OptionButton.new()
	shop_filter.custom_minimum_size = Vector2(190, 38)
	for filter_name in RARITY_FILTERS:
		shop_filter.add_item(_localize_rarity(filter_name))
	shop_filter.select(0)
	shop_filter.item_selected.connect(_on_filter_selected)
	top.add_child(shop_filter)

	page.add_child(_label("Открой кейс — получи случайный танк из его набора. Шанс у танков внутри одного кейса одинаковый.", 13, Color("#a9bad0")))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_child(scroll)
	shop_cases = VBoxContainer.new()
	shop_cases.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shop_cases.add_theme_constant_override("separation", 9)
	scroll.add_child(shop_cases)


func _build_inventory_tab(tabs: TabContainer) -> void:
	var page := VBoxContainer.new()
	page.name = _t("Инвентарь")
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 10)
	tabs.add_child(page)
	inventory_summary = _label("Твои танки", 16, Color("#b9d4ff"))
	page.add_child(inventory_summary)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_child(scroll)
	inventory_list = VBoxContainer.new()
	inventory_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inventory_list.add_theme_constant_override("separation", 8)
	scroll.add_child(inventory_list)


func _label(text_value: String, font_size: int = 14, color: Color = Color.WHITE) -> Label:
	var label := Label.new()
	label.text = _t(text_value)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _panel_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(10)
	style.content_margin_left = 14
	style.content_margin_top = 12
	style.content_margin_right = 14
	style.content_margin_bottom = 12
	return style


func _button_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(9)
	style.content_margin_left = 12
	style.content_margin_top = 8
	style.content_margin_right = 12
	style.content_margin_bottom = 8
	return style


func _make_button(text_value: String, primary: bool) -> Button:
	var button := Button.new()
	button.text = _t(text_value)
	button.custom_minimum_size = Vector2(132, 42)
	button.add_theme_font_size_override("font_size", 15)
	if primary:
		button.add_theme_color_override("font_color", Color("#f6fbff"))
		button.add_theme_stylebox_override("normal", _button_style(Color("#246d9f"), Color("#398fc2")))
		button.add_theme_stylebox_override("hover", _button_style(Color("#2d82b8"), Color("#56b4e3")))
		button.add_theme_stylebox_override("pressed", _button_style(Color("#174e76"), Color("#246d9f")))
	else:
		button.add_theme_color_override("font_color", Color("#dce8f5"))
		button.add_theme_stylebox_override("normal", _button_style(Color("#303e50"), Color("#4b617c")))
		button.add_theme_stylebox_override("hover", _button_style(Color("#40556e"), Color("#6785a6")))
		button.add_theme_stylebox_override("pressed", _button_style(Color("#243244"), Color("#40556e")))
	return button


func _on_manual_click() -> void:
	var now_ms := Time.get_ticks_msec()
	var minimum_interval_ms := 1000.0 / float(_get_max_manual_cps())
	if float(now_ms - _last_manual_click_ms) < minimum_interval_ms:
		click_guard_label.text = _t("Слишком быстро! Лимит: %d кликов/сек. Улучши скорость клика.") % _get_max_manual_cps()
		click_guard_label.add_theme_color_override("font_color", Color("#ff9b83"))
		_guard_timer = 1.8
		_last_manual_click_ms = now_ms
		return
	_last_manual_click_ms = now_ms
	click_guard_label.text = _t("Клик засчитан. Лимит: %d кликов/сек.") % _get_max_manual_cps()
	click_guard_label.add_theme_color_override("font_color", Color("#9eafc4"))
	_add_click_points(_get_click_value())


func _add_click_points(amount: int) -> void:
	if amount > 0:
		click_points += amount


func _convert_clicks_to_currency() -> void:
	var convertible_clicks := int(floor(float(click_points) / 10.0)) * 10
	if convertible_clicks < 10:
		_show_notice("Нужно накопить хотя бы 10 кликов для конвертации.")
		return
	var amount := float(convertible_clicks) / 10.0
	if game_mode == "normal":
		coins += amount
	else:
		var rate := maxf(0.000001, float(market_values.get(selected_currency, 1.0)))
		currency_wallet[selected_currency] = float(currency_wallet.get(selected_currency, 0.0)) + amount / rate
	click_points -= convertible_clicks
	_refresh_all()
	_save_game()


func _convert_currency_to_clicks() -> void:
	var amount := int(conversion_input.text) if conversion_input.text.is_valid_int() else 0
	if amount <= 0:
		_show_notice("Введи целое положительное количество монетного эквивалента.")
		return
	if not _can_afford_base_value(float(amount)):
		_show_notice(_t("Недостаточно средств. Нужно: %s.") % _format_price(float(amount)))
		return
	if not _spend_base_value(float(amount)):
		return
	click_points += amount * 10
	conversion_input.clear()
	_refresh_all()
	_save_game()


func _on_currency_selected(index: int) -> void:
	if index >= 0 and index < CURRENCY_IDS.size():
		selected_currency = CURRENCY_IDS[index]
		_refresh_hud()
		_save_game()


func _get_click_value() -> int:
	return int(pow(2.0, float(power_level)))


func _get_max_manual_cps() -> int:
	return mini(30, 6 + click_speed_level * 2)


func _get_auto_clicks_per_second() -> float:
	return 1.0 + float(auto_speed_level)


func _get_passive_income_per_second() -> float:
	var total := 0.0
	for tank_id in inventory:
		var tank: Dictionary = tank_by_id.get(tank_id, {})
		total += float(tank.get("coins_per_second", 0.0))
	return total * (1.0 + 0.5 * float(income_level))


func _wallet_total_value() -> float:
	var total := 0.0
	for currency_id in CURRENCY_IDS:
		total += float(currency_wallet.get(currency_id, 0.0)) * float(market_values.get(currency_id, CURRENCY_ANCHORS[currency_id]))
	return total


func _add_base_value(amount: float) -> void:
	if amount <= 0.0:
		return
	if game_mode == "normal":
		coins += amount
		return
	var rate := maxf(0.000001, float(market_values.get(selected_currency, 1.0)))
	currency_wallet[selected_currency] = float(currency_wallet.get(selected_currency, 0.0)) + amount / rate


func _can_afford_base_value(amount: float) -> bool:
	if game_mode == "normal":
		return coins + 0.000001 >= amount
	return _wallet_total_value() + 0.000001 >= amount


func _spend_base_value(amount: float) -> bool:
	if amount <= 0.0:
		return true
	if game_mode == "normal":
		if coins + 0.000001 < amount:
			return false
		coins = maxf(0.0, coins - amount)
		return true
	if _wallet_total_value() + 0.000001 < amount:
		return false
	var remaining := amount
	# Spend currencies in a stable order, valuing every unit at the live market rate.
	for currency_id in CURRENCY_IDS:
		if remaining <= 0.000001:
			break
		var balance := float(currency_wallet.get(currency_id, 0.0))
		var rate := maxf(0.000001, float(market_values.get(currency_id, CURRENCY_ANCHORS[currency_id])))
		var available_value := balance * rate
		var spend_value := minf(remaining, available_value)
		currency_wallet[currency_id] = maxf(0.0, balance - spend_value / rate)
		remaining -= spend_value
	return remaining <= 0.001


func _upgrade_cost(key: String) -> int:
	match key:
		"power":
			return int(round(25.0 * pow(3.0, float(power_level))))
		"auto":
			return 20
		"auto_speed":
			return int(round(10.0 * pow(1.8, float(auto_speed_level))))
		"click_speed":
			return int(round(15.0 * pow(2.0, float(click_speed_level))))
		"income":
			return int(round(30.0 * pow(1.9, float(income_level))))
	return 0


func _buy_upgrade(key: String) -> void:
	var cost := float(_upgrade_cost(key))
	if not _can_afford_base_value(cost):
		_show_notice(_t("Не хватает средств. Нужно: %s.") % _format_price(cost))
		return
	match key:
		"power":
			if power_level >= 8:
				return
			power_level += 1
		"auto":
			if auto_unlocked:
				return
			auto_unlocked = true
		"auto_speed":
			if not auto_unlocked or auto_speed_level >= 20:
				return
			auto_speed_level += 1
		"click_speed":
			if click_speed_level >= 12:
				return
			click_speed_level += 1
		"income":
			if income_level >= 20:
				return
			income_level += 1
	if not _spend_base_value(cost):
		return
	_refresh_all()
	_save_game()


func _on_filter_selected(index: int) -> void:
	if index >= 0 and index < RARITY_FILTERS.size():
		_current_filter = RARITY_FILTERS[index]
		_refresh_shop()


func _refresh_shop() -> void:
	if not is_instance_valid(shop_cases):
		return
	for child in shop_cases.get_children():
		child.queue_free()
	for case_data in case_list:
		if _current_filter != "Все" and str(case_data.get("rarity", "")) != _current_filter:
			continue
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", _panel_style(Color("#1b2736"), Color("#34485f")))
		shop_cases.add_child(panel)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		panel.add_child(row)
		var text_column := VBoxContainer.new()
		text_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text_column)
		var case_rarity := str(case_data.get("rarity", "Обычный"))
		var name_label := _label(str(case_data.get("name", "Case")), 17, _rarity_color(case_rarity))
		text_column.add_child(name_label)
		text_column.add_child(_label(_t("Rarity: %s") % _localize_rarity(case_rarity), 11, _rarity_color(case_rarity)))
		var description := _label(_localize_case_description(str(case_data.get("description", ""))), 13, Color("#c1cede"))
		description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text_column.add_child(description)
		var pool_names: Array[String] = []
		for tank_id in case_data.get("tank_ids", []):
			var tank: Dictionary = tank_by_id.get(str(tank_id), {})
			if not tank.is_empty():
				pool_names.append(str(tank.get("name", tank_id)))
		var pool_text := ""
		for pool_index in range(pool_names.size()):
			if pool_index > 0:
				pool_text += ", "
			pool_text += pool_names[pool_index]
		var pool_label := _label(_t("В наборе: ") + pool_text, 12, Color("#8fa4bd"))
		pool_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text_column.add_child(pool_label)
		var price := float(case_data.get("price", 0))
		var action_column := VBoxContainer.new()
		action_column.custom_minimum_size = Vector2(205, 0)
		action_column.add_theme_constant_override("separation", 5)
		row.add_child(action_column)
		action_column.add_child(_label("Количество кейсов:", 11, Color("#a9bad0")))
		var quantity := SpinBox.new()
		quantity.min_value = 1
		quantity.max_value = 1000
		quantity.step = 1
		quantity.value = 1
		quantity.suffix = "x"
		quantity.custom_minimum_size = Vector2(205, 34)
		action_column.add_child(quantity)
		var button := _make_button(_t("Откр. ×%d · %s") % [1, _format_price(price)], true)
		button.custom_minimum_size = Vector2(205, 48)
		button.pressed.connect(_open_case.bind(str(case_data.get("id", "")), quantity))
		quantity.value_changed.connect(_on_case_quantity_changed.bind(button, price, quantity))
		action_column.add_child(button)


func _on_case_quantity_changed(value: float, button: Button, unit_price: float, quantity_control: SpinBox) -> void:
	var integer_value := clampi(roundi(value), 1, 1000)
	if is_instance_valid(quantity_control) and not is_equal_approx(value, float(integer_value)):
		quantity_control.value = float(integer_value)
		return
	if is_instance_valid(button):
		button.text = _t("Откр. ×%d · %s") % [integer_value, _format_price(unit_price * float(integer_value))]


func _open_case(case_id: String, quantity_control: SpinBox) -> void:
	var case_data: Dictionary = {}
	for entry in case_list:
		if str(entry.get("id", "")) == case_id:
			case_data = entry
			break
	if case_data.is_empty() or not is_instance_valid(quantity_control):
		return
	var quantity := clampi(int(quantity_control.value), 1, 1000)
	var unit_price := float(case_data.get("price", 0))
	var total_price := unit_price * float(quantity)
	if not _can_afford_base_value(total_price):
		_show_notice(_t("Недостаточно средств для этого кейса. Нужно: %s.") % _format_price(total_price))
		return
	var candidates: Array[String] = []
	for tank_id in case_data.get("tank_ids", []):
		if tank_by_id.has(str(tank_id)):
			candidates.append(str(tank_id))
	if candidates.is_empty():
		_show_notice(_t("В этом кейсе пока нет танков."))
		return
	if not _spend_base_value(total_price):
		return
	var drop_counts: Dictionary = {}
	for _case_index in range(quantity):
		var won_id := candidates[_rng.randi_range(0, candidates.size() - 1)]
		inventory.append(won_id)
		drop_counts[won_id] = int(drop_counts.get(won_id, 0)) + 1
	var result_lines: Array[String] = []
	for tank in tank_list:
		var tank_id := str(tank.get("id", ""))
		var won_count := int(drop_counts.get(tank_id, 0))
		if won_count > 0:
			result_lines.append("%s ×%d" % [str(tank.get("name", tank_id)), won_count])
	var result_text := "\n".join(result_lines)
	_refresh_all()
	_save_game()
	_show_notice(_t("Открыто кейсов: %d\nПолученные танки:\n%s\n\nВсе танки добавлены в инвентарь.") % [quantity, result_text])


func _refresh_inventory() -> void:
	if not is_instance_valid(inventory_list):
		return
	for child in inventory_list.get_children():
		child.queue_free()
	var counts: Dictionary = {}
	for tank_id in inventory:
		counts[tank_id] = int(counts.get(tank_id, 0)) + 1
	var total_income := _get_passive_income_per_second()
	var income_unit := _t("экв./сек") if game_mode == "economic" else _t("монет/сек")
	inventory_summary.text = _t("Танков: %d  •  Пассивный доход: %s %s  •  Бонус производства: x%.1f") % [inventory.size(), _format_amount(total_income), income_unit, 1.0 + 0.5 * float(income_level)]
	var added := false
	for tank in tank_list:
		var tank_id := str(tank.get("id", ""))
		var count := int(counts.get(tank_id, 0))
		if count <= 0:
			continue
		added = true
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", _panel_style(Color("#1b2736"), Color("#34485f")))
		inventory_list.add_child(panel)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		panel.add_child(row)
		row.add_child(_make_tank_art(tank, Vector2(86, 72)))
		var text_column := VBoxContainer.new()
		text_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text_column)
		text_column.add_child(_label(_t("%s  ×%d") % [str(tank.get("name", tank_id)), count], 16, _rarity_color(str(tank.get("rarity", "Обычный")))))
		text_column.add_child(_label(_t("%s • %s • %s") % [_localize_nation(str(tank.get("nation", ""))), str(tank.get("year", "")), _localize_rarity(str(tank.get("rarity", "")))], 12, Color("#a9bad0")))
		var one_income := float(tank.get("coins_per_second", 0.0)) * (1.0 + 0.5 * float(income_level))
		var unit_text := _t("экв./сек") if game_mode == "economic" else _t("монет/сек")
		text_column.add_child(_label(_t("Доход: %s %s за 1 танк  •  Продажа: %s экв.") % [_format_amount(one_income), unit_text, _format_amount(float(tank.get("sell_value", 0)))], 12, Color("#8fe0b0")))
		var sell_button := _make_button(_t("Продать 1 · +%s") % _format_price(float(tank.get("sell_value", 0))), false)
		sell_button.custom_minimum_size = Vector2(190, 54)
		sell_button.pressed.connect(_sell_one_tank.bind(tank_id))
		row.add_child(sell_button)
	if not added:
		inventory_list.add_child(_label("Инвентарь пуст. Открой первый кейс в магазине!", 16, Color("#9eafc4")))


func _make_tank_art(tank: Dictionary, size: Vector2) -> Control:
	var art_panel := PanelContainer.new()
	art_panel.custom_minimum_size = size
	art_panel.add_theme_stylebox_override("panel", _panel_style(Color("#202d3d"), Color("#3b506a")))
	var image_path := str(tank.get("image", ""))
	if image_path != "" and ResourceLoader.exists(image_path):
		var texture_rect := TextureRect.new()
		texture_rect.texture = load(image_path)
		texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		texture_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		art_panel.add_child(texture_rect)
	else:
		var fallback := CenterContainer.new()
		art_panel.add_child(fallback)
		var fallback_label := _label("NO ART\n" + str(tank.get("id", "")), 10, Color("#8ea5bf"))
		fallback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		fallback.add_child(fallback_label)
	return art_panel


func _sell_one_tank(tank_id: String) -> void:
	var index := inventory.find(tank_id)
	if index < 0 or not tank_by_id.has(tank_id):
		return
	var tank: Dictionary = tank_by_id[tank_id]
	inventory.remove_at(index)
	_add_base_value(float(tank.get("sell_value", 0)))
	_refresh_all()
	_save_game()


func _refresh_upgrades() -> void:
	if upgrade_controls.is_empty():
		return
	var power_info: Dictionary = upgrade_controls["power"]
	power_info["info"].text = _t("Уровень %d/8 • сила следующего клика: x%d") % [power_level, int(pow(2.0, float(power_level + 1)))]
	_set_upgrade_button("power", _t("Купить · %s") % _format_price(float(_upgrade_cost("power"))), power_level >= 8)

	var auto_info: Dictionary = upgrade_controls["auto"]
	auto_info["info"].text = _t("Статус: %s") % (_t("включён") if auto_unlocked else _t("закрыт"))
	_set_upgrade_button("auto", "Куплено" if auto_unlocked else _t("Купить · %s") % _format_price(20.0), auto_unlocked)

	var auto_speed_info: Dictionary = upgrade_controls["auto_speed"]
	auto_speed_info["info"].text = _t("Уровень %d/20 • скорость: %.0f клик/сек") % [auto_speed_level, _get_auto_clicks_per_second()]
	_set_upgrade_button("auto_speed", _t("Купить · %s") % _format_price(float(_upgrade_cost("auto_speed"))), (not auto_unlocked) or auto_speed_level >= 20)

	var speed_info: Dictionary = upgrade_controls["click_speed"]
	speed_info["info"].text = _t("Уровень %d/12 • текущий лимит: %d кликов/сек") % [click_speed_level, _get_max_manual_cps()]
	_set_upgrade_button("click_speed", _t("Купить · %s") % _format_price(float(_upgrade_cost("click_speed"))), click_speed_level >= 12)

	var income_info: Dictionary = upgrade_controls["income"]
	income_info["info"].text = _t("Уровень %d/20 • множитель дохода: x%.1f") % [income_level, 1.0 + 0.5 * float(income_level)]
	_set_upgrade_button("income", _t("Купить · %s") % _format_price(float(_upgrade_cost("income"))), income_level >= 20)


func _set_upgrade_button(key: String, text_value: String, disabled: bool) -> void:
	var button: Button = upgrade_controls[key]["button"]
	button.text = _t(text_value)
	button.disabled = disabled
	button.modulate = Color("#8493a5") if disabled else Color.WHITE


func _update_market_rates() -> void:
	for currency_id in CURRENCY_IDS:
		var anchor := float(CURRENCY_ANCHORS[currency_id])
		var current := float(market_values.get(currency_id, anchor))
		# Small random market movement plus gentle mean reversion keeps the market bounded.
		var random_move := _rng.randf_range(-0.0035, 0.0035)
		var mean_reversion := ((anchor - current) / anchor) * 0.0015
		market_values[currency_id] = clampf(current * (1.0 + random_move + mean_reversion), anchor * 0.65, anchor * 1.40)
	_refresh_market_label()


func _refresh_market_label() -> void:
	if not is_instance_valid(market_label) or game_mode != "economic":
		return
	var rate_parts: Array[String] = []
	var wallet_parts: Array[String] = []
	for currency_id in CURRENCY_IDS:
		var symbol: String = CURRENCY_SYMBOLS[currency_id]
		var value := float(market_values.get(currency_id, CURRENCY_ANCHORS[currency_id]))
		var balance := float(currency_wallet.get(currency_id, 0.0))
		rate_parts.append(_t("1 %s = %s экв.") % [symbol, _format_rate(value)])
		wallet_parts.append("%s: %s" % [symbol, _format_currency_balance(balance)])
	var rates_text := ""
	var wallet_text := ""
	for index in range(rate_parts.size()):
		if index > 0:
			rates_text += "  •  "
			wallet_text += "  •  "
		rates_text += rate_parts[index]
		wallet_text += wallet_parts[index]
	market_label.text = _t("КУРСЫ РЫНКА (обновляются каждую секунду): %s\nКОШЕЛЁК: %s") % [rates_text, wallet_text]


func _refresh_hud() -> void:
	if not is_instance_valid(coins_label):
		return
	if game_mode == "normal":
		coins_label.text = _t("Монеты: %s") % _format_amount(coins)
	else:
		coins_label.text = _t("Стоимость кошелька: %s экв.") % _format_amount(_wallet_total_value())
	click_points_label.text = _t("Клики в запасе: %d  •  можно конвертировать: %d экв.") % [click_points, int(click_points / 10)]
	var income_unit := _t("экв./сек") if game_mode == "economic" else _t("монет/сек")
	passive_income_label.text = _t("Доход танков: %s %s") % [_format_amount(_get_passive_income_per_second()), income_unit]
	if is_instance_valid(click_power_label):
		click_power_label.text = _t("Сила клика: x%d  •  автокликер: %s") % [_get_click_value(), ("%.0f %s" % [_get_auto_clicks_per_second(), _t("клик/сек")]) if auto_unlocked else _t("не куплен")]
	if is_instance_valid(click_convert_button):
		click_convert_button.disabled = click_points < 10
		click_convert_button.text = _t("Конвертировать клики · %d экв.") % int(click_points / 10)
	if game_mode == "economic":
		_refresh_market_label()


func _refresh_all() -> void:
	_refresh_hud()
	_refresh_upgrades()
	_refresh_shop()
	_refresh_inventory()


func _rarity_color(rarity: String) -> Color:
	match rarity:
		"Обычный":
			return Color("#d0d8e2")
		"Редкий":
			return Color("#70b7ff")
		"Мифический":
			return Color("#cf9bff")
		"Легендарный":
			return Color("#ffbd69")
		"Космический":
			return Color("#72e4dc")
	return Color.WHITE


func _format_amount(value: float) -> String:
	if value >= 1.0e12:
		return "%.2f %s" % [value / 1.0e12, _t("трлн")]
	if value >= 1.0e9:
		return "%.2f %s" % [value / 1.0e9, _t("млрд")]
	if value >= 1.0e6:
		return "%.2f %s" % [value / 1.0e6, _t("млн")]
	if value >= 1000.0:
		return "%.1f %s" % [value / 1000.0, _t("тыс.")]
	if value < 10.0 and value != floor(value):
		return "%.2f" % value
	return str(int(floor(value)))


func _format_price(value: float) -> String:
	if game_mode == "economic":
		return "%s %s" % [_format_amount(value), _t("экв.")]
	return "%s %s" % [_format_amount(value), _t("монет")]


func _format_rate(value: float) -> String:
	if value >= 1000.0:
		return "%.2f" % value
	if value >= 10.0:
		return "%.3f" % value
	return "%.4f" % value


func _format_currency_balance(value: float) -> String:
	if value >= 1000.0:
		return "%.2f" % value
	if value >= 1.0:
		return "%.3f" % value
	return "%.4f" % value


func _show_notice(message: String) -> void:
	if not is_instance_valid(popup_dialog):
		return
	popup_dialog.dialog_text = _t(message)
	popup_dialog.popup_centered(Vector2i(480, 230))
