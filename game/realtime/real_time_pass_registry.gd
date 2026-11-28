extends RefCounted

var serial := 0
var records := {}


func reset() -> void:
	serial = 0
	records.clear()


func open(data: Dictionary) -> Dictionary:
	if String(data.get("possession_id", "")).is_empty() \
	or String(data.get("source_id", "")).is_empty() \
	or String(data.get("intended_receiver_id", "")).is_empty() \
	or data.get("pass_type") not in ["INBOUND", "LIVE_PASS"]:
		return {"error": "Pass release is missing identity or classification."}
	serial += 1
	var record = data.duplicate(true)
	record["pass_id"] = "pass:%d" % serial
	record["status"] = "OPEN"
	records[record.pass_id] = record
	return record.duplicate(true)


func close(pass_id: String, seed: int, possession: String, receiver: String, outcome: String) -> String:
	if not records.has(pass_id):
		return "Unknown pass ID: " + pass_id
	var record: Dictionary = records[pass_id]
	if record.status != "OPEN":
		return "Pass ID already closed: " + pass_id
	if int(record.game_seed) != seed or String(record.possession_id) != possession:
		return "Pass game or possession mismatch: " + pass_id
	if outcome == "CAUGHT" and receiver != String(record.intended_receiver_id):
		return "Pass receiver mismatch: " + pass_id
	if outcome not in ["CAUGHT", "INTERCEPTED", "LOST", "CANCELED"]:
		return "Invalid pass closure: " + outcome
	record["status"] = outcome
	record["actual_receiver_id"] = receiver
	return ""
