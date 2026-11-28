extends Node

func _ready() -> void:
	var repo = get_node("/root/BasketballDataRepository")
	print("\n=== PHASE 1 DATA FOUNDATION VALIDATION ===")

	if not repo.loaded:
		push_error("Data repository did not load.")
		for issue in repo.load_issues:
			push_error(issue)
		get_tree().quit()
		return
	var pass_ok = true

	print("NBA players: ", repo.players.size())
	print("NBA teams: ", repo.nba_teams.size())
	print("Historical stints: ", repo.stints_by_key.size())
	print("Overall ratings: ", repo.overalls.size())
	print("Attribute sets: ", repo.attributes.size())
	print("Jersey numbers: ", repo.jersey_numbers.size())
	print("Draftable team-seasons: ", repo.draftable_team_seasons.size())
	print("PFA franchises: ", repo.pfa_franchises.size())

	var curry = repo.get_player("curryst01")
	var curry_stint = repo.get_historical_stint("curryst01", 2026, "GSW")
	if curry == null or curry_stint == null:
		push_error("Validation player/stint not found.")
		pass_ok = false
	else:
		var rating = repo.get_rating_for_stint(curry_stint)
		var attrs = repo.get_attributes_for_stint(curry_stint)
		var jersey = repo.get_jersey_number_for_stint(curry_stint)
		var nba_team = repo.get_nba_team(curry_stint.team_code)
		print("VALID PLAYER")
		print("  Stable ID: ", curry.stable_id)
		print("  Name: ", curry.name)
		print("  Coarse position: ", curry.coarse_position)
		print("  Season/team: ", curry_stint.season, "/", curry_stint.team_code)
		print("  NBA provenance: ", nba_team.city, " ", nba_team.name)
		print("  Stint position: ", curry_stint.position)
		print("  Eligible slots: ", curry_stint.eligible_slots)
		print("  Overall: ", rating.overall if rating.available else "missing")
		print("  Attribute count: ", attrs.values.size())
		print("  Stats: ", curry_stint.points_per_game, " PPG / ", curry_stint.rebounds_per_game, " RPG / ", curry_stint.assists_per_game, " APG")
		print("  Jersey number: ", jersey if not jersey.is_empty() else "missing")
		pass_ok = rating.available and not attrs.values.is_empty()

	var lvh = repo.get_pfa_franchise("LVH")
	if lvh == null:
		push_error("LVH PFA franchise not found.")
		pass_ok = false
	else:
		print("VALID PFA FRANCHISE")
		print("  Team code: ", lvh.code)
		print("  Identity: ", lvh.identity_name())
		print("  Division: ", lvh.division)
		print("  Colors: ", lvh.colors)
		print("  Arena: ", lvh.arena)
		print("  Logo: ", lvh.logo_small)
		print("  Court: ", lvh.court)
		print("  Replaces NBA: ", lvh.replaced_nba_codes)

	var clippers = repo.resolve_pfa_for_nba("LAC")
	var gsw = repo.resolve_pfa_for_nba("GSW")
	pass_ok = pass_ok and clippers != null and gsw != null
	print("PROVENANCE SEPARATION")
	print("  LAC resolves to: ", clippers.code if clippers != null else "none")
	print("  GSW resolves to: ", gsw.identity_name() if gsw != null else "none")
	print("=== DATA FOUNDATION VALIDATION COMPLETE ===\n")

	print("PHASE 1 RESULT: ", "PASS" if pass_ok else "FAIL")
	if not pass_ok:
		push_error("PHASE 1 RESULT: FAIL")
	get_tree().quit()
