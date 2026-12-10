class_name AndroidStoragePermission
extends RefCounted
## Android 端末で共有ストレージへのアクセス権限を確認し、未許可時は設定画面または許可ダイアログを開く。

const ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION := "android.settings.MANAGE_APP_ALL_FILES_ACCESS_PERMISSION"
const ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION := "android.settings.MANAGE_ALL_FILES_ACCESS_PERMISSION"
const PERMISSION_READ_EXTERNAL_STORAGE := "android.permission.READ_EXTERNAL_STORAGE"
const FLAG_ACTIVITY_NEW_TASK := 0x10000000
const API_LEVEL_ANDROID_11 := 30

# 自動テスト用の差し替えフック
static var _test_is_android: Variant = null
static var _test_jni: Object = null
static var _test_runtime: Object = null
static var _test_granted_permissions: Variant = null
static var _test_request_permission_hook: Callable = Callable()
static var _test_request_override: Callable = Callable()


## テスト用の差し替えフックをすべて初期状態に戻す。
static func reset_test_hooks() -> void:
	_test_is_android = null
	_test_jni = null
	_test_runtime = null
	_test_granted_permissions = null
	_test_request_permission_hook = Callable()
	_test_request_override = Callable()


## 実行環境が Android（またはテストで Android 扱い）かを返す。
static func is_android() -> bool:
	if _test_is_android is bool:
		return _test_is_android

	return OS.has_feature("android")


## 共有ストレージを読み取れる権限があるかを返す。非 Android では常に true。
static func has_external_storage_access() -> bool:
	if not is_android():
		return true

	var jni := _get_jni()

	if jni == null:
		return _granted_permissions().has(PERMISSION_READ_EXTERNAL_STORAGE)

	var api_level := _android_api_level(jni)

	if api_level >= API_LEVEL_ANDROID_11:
		var query := _query_external_storage_manager(jni)
		return bool(query.granted) if bool(query.ok) else false

	if api_level == 0:
		var query := _query_external_storage_manager(jni)
		if bool(query.ok):
			return bool(query.granted)

	return _granted_permissions().has(PERMISSION_READ_EXTERNAL_STORAGE)


## 権限が未許可なら設定画面または許可ダイアログを開き、リクエストを発行した場合 true を返す。
static func request_external_storage_access() -> bool:
	if _test_request_override.is_valid():
		return bool(_test_request_override.call())

	if not is_android():
		return false

	if has_external_storage_access():
		return false

	var jni := _get_jni()

	if jni != null and _uses_all_files_access(jni):
		return _open_all_files_access_settings()

	if _test_request_permission_hook.is_valid():
		_test_request_permission_hook.call(PERMISSION_READ_EXTERNAL_STORAGE)
	else:
		OS.request_permission(PERMISSION_READ_EXTERNAL_STORAGE)

	return true


static func _get_jni() -> Object:
	if _test_jni != null:
		return _test_jni

	if Engine.has_singleton("JavaClassWrapper"):
		return Engine.get_singleton("JavaClassWrapper")

	return null


static func _get_runtime() -> Object:
	if _test_runtime != null:
		return _test_runtime

	if Engine.has_singleton("AndroidRuntime"):
		return Engine.get_singleton("AndroidRuntime")

	return null


static func _granted_permissions() -> PackedStringArray:
	if _test_granted_permissions is PackedStringArray:
		return _test_granted_permissions

	if _test_granted_permissions is Array:
		return PackedStringArray(_test_granted_permissions)

	return OS.get_granted_permissions()


static func _call_result(jni: Object, object: Object, method: String, arguments := []) -> Dictionary:
	if object == null:
		return {"ok": false, "value": null}

	var result: Variant = object.callv(method, arguments)

	if jni != null and jni.call("get_exception") != null:
		return {"ok": false, "value": null}

	return {"ok": true, "value": result}


static func _call_once(jni: Object, object: Object, method: String, arguments := []) -> Variant:
	var result := _call_result(jni, object, method, arguments)
	return result.value if bool(result.ok) else null


static func _wrap_class(jni: Object, class_name_str: String) -> Object:
	if jni == null:
		return null

	var wrapped: Variant = jni.call("wrap", class_name_str)
	return wrapped if wrapped is Object else null


static func _android_api_level(jni: Object) -> int:
	var version_obj := _wrap_class(jni, "android.os.Build$VERSION")

	if version_obj == null:
		return 0

	var sdk: Variant = version_obj.get("SDK_INT")

	if sdk is int and sdk > 0:
		return sdk

	return 0


static func _query_external_storage_manager(jni: Object) -> Dictionary:
	var env_obj := _wrap_class(jni, "android.os.Environment")

	if env_obj == null:
		return {"ok": false, "granted": false}

	var res := _call_result(jni, env_obj, "isExternalStorageManager")

	# Godot の JavaClassWrapper は JNI の jboolean を int (0/1) で返すため bool と int の両方を受け入れる
	if bool(res.ok) and (res.value is bool or res.value is int):
		return {"ok": true, "granted": bool(res.value)}

	return {"ok": false, "granted": false}


static func _uses_all_files_access(jni: Object) -> bool:
	var api_level := _android_api_level(jni)

	if api_level >= API_LEVEL_ANDROID_11:
		return true

	if api_level == 0:
		return bool(_query_external_storage_manager(jni).ok)

	return false


static func _open_all_files_access_settings() -> bool:
	var jni := _get_jni()
	var runtime := _get_runtime()

	if jni == null or runtime == null:
		return false

	var activity_var: Variant = runtime.call("getActivity")
	var context_var: Variant = runtime.call("getApplicationContext")
	var activity: Object = activity_var if activity_var is Object else null
	var context: Object = context_var if context_var is Object else null
	var launcher: Object = activity if activity != null else context

	if launcher == null:
		return false

	var package_res := _call_result(jni, launcher, "getPackageName")
	var package_name := str(package_res.value) if bool(package_res.ok) and package_res.value != null else ""

	if package_name.is_empty() and context != null and launcher != context:
		package_res = _call_result(jni, context, "getPackageName")
		package_name = str(package_res.value) if bool(package_res.ok) and package_res.value != null else ""

	var intent_class := _wrap_class(jni, "android.content.Intent")
	var uri_class := _wrap_class(jni, "android.net.Uri")

	if intent_class == null:
		return false

	# まず対象アプリ専用の「すべてのファイルへのアクセス」設定画面を開く
	if not package_name.is_empty() and uri_class != null:
		var uri: Variant = _call_once(jni, uri_class, "parse", ["package:" + package_name])
		var app_intent_var: Variant = _call_once(jni, intent_class, "Intent", [ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION])

		if uri != null and app_intent_var is Object:
			var app_intent := app_intent_var as Object
			var set_data_res := _call_result(jni, app_intent, "setData", [uri])

			if bool(set_data_res.ok) and _start_activity(jni, activity, context, app_intent):
				return true

	# 専用画面を開けない端末ではアプリ一覧の許可画面へフォールバックする
	var fallback_intent_var: Variant = _call_once(jni, intent_class, "Intent", [ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION])

	if fallback_intent_var is Object:
		return _start_activity(jni, activity, context, fallback_intent_var as Object)

	return false


static func _start_activity(jni: Object, activity: Object, context: Object, intent: Object) -> bool:
	if intent == null:
		return false

	if activity != null and bool(_call_result(jni, activity, "startActivity", [intent]).ok):
		return true

	if context != null:
		if bool(_call_result(jni, intent, "addFlags", [FLAG_ACTIVITY_NEW_TASK]).ok):
			if bool(_call_result(jni, context, "startActivity", [intent]).ok):
				return true

	return false
