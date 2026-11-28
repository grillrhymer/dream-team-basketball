class_name PfaPresentationProfile
extends RefCounted

var code: String = ""
var city: String = ""
var team_name: String = ""
var display_name: String = ""
var division: String = ""
var arena_name: String = ""
var colors: Array[Color] = []
var primary_color: Color = Color("#344054")
var secondary_color: Color = Color("#344054")
var accent_color: Color = Color("#344054")
var logo: Texture2D
var logo_small: Texture2D
var court: Texture2D
var arena_art: Texture2D
var court_source_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0)
var environment_court_source_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0)
var court_source_size: Vector2i = Vector2i.ZERO
var court_source_aspect: float = 0.0
var court_calibration: Dictionary = {}
var court_fit_mode: String = "full_texture"
var asset_paths: Dictionary = {}
var asset_status: Dictionary = {}
var asset_issues: Array[String] = []


func to_dictionary() -> Dictionary:
	return {
		"code": code,
		"city": city,
		"team_name": team_name,
		"name": display_name,
		"division": division,
		"arena": arena_name,
		"colors": colors.duplicate(),
		"primary_color": primary_color,
		"secondary_color": secondary_color,
		"accent_color": accent_color,
		"color": primary_color.to_html(false),
		"logo": logo,
		"logo_small": logo_small,
		"court": court,
		"arena_art": arena_art,
		"court_source_rect": court_source_rect,
		"environment_court_source_rect": environment_court_source_rect,
		"court_source_size": court_source_size,
		"court_source_aspect": court_source_aspect,
		"court_calibration": court_calibration.duplicate(true),
		"court_fit_mode": court_fit_mode,
		"asset_paths": asset_paths.duplicate(true),
		"asset_status": asset_status.duplicate(true),
		"asset_issues": asset_issues.duplicate(),
	}
