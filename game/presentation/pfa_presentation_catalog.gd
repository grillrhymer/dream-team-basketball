class_name PfaPresentationCatalog
extends RefCounted

const ProfileScript = preload("res://game/presentation/pfa_presentation_profile.gd")
const ARENA_PANEL_COURT_CROP := Rect2(0.097, 0.197, 0.806, 0.562)
const COURT_ASPECT := 94.0 / 50.0

var repository
var profiles: Dictionary = {}


func configure(data_repository) -> void:
	repository = data_repository
	profiles.clear()


func get_profile(code: String):
	if code.is_empty() or repository == null:
		return null
	if profiles.has(code):
		return profiles[code]
	var franchise = repository.get_pfa_franchise(code)
	if franchise == null:
		return null

	var profile = ProfileScript.new()
	profile.code = franchise.code
	profile.city = franchise.city
	profile.team_name = franchise.name
	profile.display_name = franchise.identity_name()
	profile.division = franchise.division
	profile.arena_name = franchise.arena
	for color_value in franchise.colors:
		profile.colors.append(Color.from_string(String(color_value), Color.TRANSPARENT))
	if profile.colors.size() > 0:
		profile.primary_color = profile.colors[0]
	profile.secondary_color = profile.colors[1] if profile.colors.size() > 1 else profile.primary_color
	profile.accent_color = profile.colors[2] if profile.colors.size() > 2 else profile.secondary_color

	profile.asset_paths = {
		"logo": franchise.logo,
		"logo_small": franchise.logo_small,
		"court": franchise.court,
		"arena_art": franchise.arena_art,
	}
	profile.logo = _load_texture(profile, "logo", franchise.logo)
	profile.logo_small = _load_texture(profile, "logo_small", franchise.logo_small)
	profile.court = _load_texture(profile, "court", franchise.court)
	profile.arena_art = _load_texture(profile, "arena_art", franchise.arena_art)
	_calibrate_court(profile)
	profiles[code] = profile
	return profile


func enumerate_profiles() -> Array:
	var result: Array = []
	if repository == null:
		return result
	for franchise in repository.enumerate_pfa_franchises():
		var profile = get_profile(String(franchise.code))
		if profile != null:
			result.append(profile)
	return result


func build_asset_audit() -> Dictionary:
	var all_profiles = enumerate_profiles()
	var report: Dictionary = {
		"franchise_count": all_profiles.size(),
		"logo_count": 0,
		"logo_small_count": 0,
		"court_count": 0,
		"arena_art_count": 0,
		"arena_names_missing": [],
		"missing_assets": [],
		"invalid_color_palettes": [],
		"franchises": [],
		"fallback_behavior": {
			"logo": "show franchise code",
			"logo_small": "use full logo or franchise code",
			"court": "draw the neutral normalized PFA court",
			"arena_art": "omit the arena backdrop",
		},
	}
	for profile in all_profiles:
		var asset_details: Dictionary = {}
		for asset_name in ["logo", "logo_small", "court", "arena_art"]:
			if String(profile.asset_status.get(asset_name, "")) == "loaded":
				report[asset_name + "_count"] += 1
			asset_details[asset_name] = {
				"required": false,
				"status": String(profile.asset_status.get(asset_name, "not_resolved")),
				"path": String(profile.asset_paths.get(asset_name, "")),
				"fallback": String(report.fallback_behavior.get(asset_name, "none")),
			}
		if profile.arena_name.is_empty():
			report.arena_names_missing.append(profile.code)
		if profile.colors.size() != 3:
			report.invalid_color_palettes.append(profile.code)
		for issue in profile.asset_issues:
			report.missing_assets.append(issue)
		report.franchises.append({
			"code": profile.code,
			"display_name": profile.display_name,
			"identity_status": "available" if not profile.display_name.is_empty() else "missing",
			"division": profile.division,
			"primary_color": profile.primary_color.to_html(false),
			"secondary_color": profile.secondary_color.to_html(false),
			"accent_color": profile.accent_color.to_html(false),
			"palette_status": "complete" if profile.colors.size() == 3 else "partial",
			"palette_fallback": (
				"repeat the last available source color"
				if not profile.colors.is_empty() else "use neutral presentation colors"
			),
			"arena_name": profile.arena_name,
			"arena_name_status": "available" if not profile.arena_name.is_empty() else "not_specified",
			"assets": asset_details,
			"court_fit_mode": profile.court_fit_mode,
			"court_source_rect": profile.court_source_rect,
			"court_source_size": profile.court_source_size,
			"court_source_aspect": profile.court_source_aspect,
			"court_calibration": profile.court_calibration.duplicate(true),
			"asset_issues": profile.asset_issues.duplicate(),
		})
	return report


func matchup_marker_colors(home_code: String, away_code: String) -> Dictionary:
	var home_profile = get_profile(home_code)
	var away_profile = get_profile(away_code)
	var home_choices: Array[Color] = _marker_color_choices(home_profile)
	var away_choices: Array[Color] = _marker_color_choices(away_profile)
	for home_color in home_choices:
		for away_color in away_choices:
			if _color_distance_squared(home_color, away_color) >= 0.2:
				return {home_code: home_color, away_code: away_color}
	return {
		home_code: Color("#344054"),
		away_code: Color("#f2f4f7"),
	}


func _load_texture(profile, asset_name: String, source_path: String) -> Texture2D:
	if source_path.is_empty():
		profile.asset_status[asset_name] = "not_specified"
		return null
	if not ResourceLoader.exists(source_path):
		profile.asset_status[asset_name] = "missing"
		profile.asset_issues.append("%s %s: resource not found at %s" % [
			profile.code, asset_name, source_path,
		])
		push_warning("PFA presentation asset is missing: " + profile.asset_issues.back())
		return null
	var resource = load(source_path)
	if resource is Texture2D:
		profile.asset_status[asset_name] = "loaded"
		return resource
	profile.asset_status[asset_name] = "invalid_type"
	profile.asset_issues.append("%s %s: expected Texture2D at %s" % [
		profile.code, asset_name, source_path,
	])
	push_warning("PFA presentation asset has an unexpected type: " + profile.asset_issues.back())
	return null


func _calibrate_court(profile) -> void:
	profile.environment_court_source_rect = ARENA_PANEL_COURT_CROP
	if profile.court == null:
		profile.court_fit_mode = "neutral_court_no_source"
		profile.court_source_rect = Rect2(0.0, 0.0, 1.0, 1.0)
		profile.court_calibration = {
			"source_loaded": false,
			"playable_region_identified": false,
			"calibration_valid": false,
			"fallback_mode": "neutral_canonical_surface",
			"alignment_status": "not_available",
			"distortion_status": "none",
			"remaining_issue": "No court texture was available.",
		}
		return

	profile.court_source_size = Vector2i(profile.court.get_width(), profile.court.get_height())
	profile.court_source_rect = (
		ARENA_PANEL_COURT_CROP
		if profile.court_source_size == Vector2i(1536, 1024)
		else Rect2(0.0, 0.0, 1.0, 1.0)
	)
	var source_pixels = profile.court_source_rect.size * Vector2(
		profile.court_source_size.x,
		profile.court_source_size.y
	)
	profile.court_source_aspect = source_pixels.x / source_pixels.y
	var aspect_delta = absf(profile.court_source_aspect - COURT_ASPECT) / COURT_ASPECT
	profile.court_fit_mode = "neutral_canonical_overlay"
	var issue = (
		"Playable source framing aspect %.3f differs from canonical %.3f; "
		+ "basket alignment cannot be guaranteed without distorting the source."
	) % [profile.court_source_aspect, COURT_ASPECT]
	if aspect_delta <= 0.01:
		issue = (
			"Source aspect is close to canonical, but basket and center alignment "
			+ "are not calibrated to the current normalized rim coordinates."
		)
	profile.court_calibration = {
		"source_loaded": true,
		"source_dimensions": {
			"width": profile.court_source_size.x,
			"height": profile.court_source_size.y,
		},
		"playable_source_rect": profile.court_source_rect,
		"environment_playable_source_rect": profile.environment_court_source_rect,
		"source_aspect": profile.court_source_aspect,
		"canonical_aspect": COURT_ASPECT,
		"relative_aspect_error": aspect_delta,
		"playable_region_identified": true,
		"basket_alignment_status": "not_verified",
		"center_alignment_status": "not_verified",
		"calibration_valid": false,
		"fallback_mode": "neutral_canonical_surface",
		"distortion_status": "source_court_not_used_as_playable_surface",
		"remaining_issue": issue,
	}


func _marker_color_choices(profile) -> Array[Color]:
	var result: Array[Color] = []
	if profile != null:
		result.append_array(profile.colors)
	if result.is_empty():
		result.append(Color("#344054"))
	return result


func _color_distance_squared(first: Color, second: Color) -> float:
	var red_delta = first.r - second.r
	var green_delta = first.g - second.g
	var blue_delta = first.b - second.b
	return red_delta * red_delta + green_delta * green_delta + blue_delta * blue_delta
