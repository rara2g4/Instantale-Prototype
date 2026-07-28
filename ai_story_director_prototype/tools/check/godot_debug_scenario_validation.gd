extends SceneTree


# ==========================================================
# シナリオスキーマと参照整合性の回帰テスト
# デモに同梱するシナリオが、起動前検証を通過できることを確認します。
# ==========================================================


const ScenarioLoaderScript = preload("res://scripts/ScenarioLoader.gd")


func _init() -> void:
	var result: Dictionary = ScenarioLoaderScript.load_scenario("res://data/scenarios/gray_bell_village.json")
	if bool(result.get("ok", false)):
		print("SCENARIO_VALIDATION_PASS")
		quit(0)
		return
	for error_value in result.get("errors", []):
		push_error("SCENARIO_VALIDATION_FAIL: %s" % str(error_value))
	quit(1)
