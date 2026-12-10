extends SceneTree
## Android 外部ストレージ権限の判定・遷移ロジック、FileDialog ガード、初回インポート連携を検証する。


class MockEnv:
	var external_storage_manager: Variant = false
	var throw_on_query := false
	var jni_ref: WeakRef

	func isExternalStorageManager() -> Variant:
		var jni_obj: Variant = jni_ref.get_ref() if jni_ref != null else null

		if throw_on_query:
			if jni_obj != null:
				jni_obj.exception = "SecurityException"
			return false

		# 実機の JavaClass::_call_method と同様に、正常呼び出し時は Java 例外状態をクリアする
		if jni_obj != null:
			jni_obj.exception = null

		return external_storage_manager


class MockVersion:
	var SDK_INT := 33


class MockUri:
	var last_parsed := ""

	func parse(text: String) -> String:
		last_parsed = text
		return text


class MockIntent:
	var action := ""
	var data := ""
	var flags: Array[int] = []

	func setAction(value: String) -> void:
		action = value

	func setData(value: Variant) -> void:
		data = str(value)

	func addFlags(flag: int) -> void:
		flags.append(flag)


class MockIntentClass:
	var created: Array[MockIntent] = []

	func Intent(action_name: String) -> MockIntent:
		var obj := MockIntent.new()
		obj.action = action_name
		created.append(obj)
		return obj


class MockLauncher:
	var package_name := "com.realm667.reticulatingsplines"
	var started_intents: Array = []
	var fail_actions: Array[String] = []
	var jni_ref: WeakRef

	func getPackageName() -> String:
		return package_name

	func startActivity(intent: Variant) -> void:
		if intent != null and str(intent.action) in fail_actions:
			var jni_obj: Variant = jni_ref.get_ref() if jni_ref != null else null
			if jni_obj != null:
				jni_obj.exception = "ActivityNotFoundException"
			return
		started_intents.append(intent)


class MockRuntime:
	var activity: Variant = null
	var context: Variant = null

	func getActivity() -> Variant:
		return activity

	func getApplicationContext() -> Variant:
		return context


class MockJni:
	var classes := {}
	var exception: Variant = null

	func wrap(name: String) -> Variant:
		return classes.get(name)

	func get_exception() -> Variant:
		var current: Variant = exception
		exception = null
		return current


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_non_android_defaults()
	_test_android_11_or_newer()
	_test_android_10_or_older()
	await _test_permission_guard()
	await _test_import_prompt_flow()
	AndroidStoragePermission.reset_test_hooks()
	print("PASS: android storage permission")
	quit()


func _setup_android_mocks(sdk_int: int) -> Dictionary:
	AndroidStoragePermission.reset_test_hooks()
	AndroidStoragePermission._test_is_android = true

	var jni := MockJni.new()
	var env := MockEnv.new()
	env.jni_ref = weakref(jni)
	var version := MockVersion.new()
	version.SDK_INT = sdk_int
	var uri := MockUri.new()
	var intent_class := MockIntentClass.new()

	jni.classes = {
		"android.os.Environment": env,
		"android.os.Build$VERSION": version,
		"android.net.Uri": uri,
		"android.content.Intent": intent_class,
	}

	var activity := MockLauncher.new()
	activity.jni_ref = weakref(jni)
	var context := MockLauncher.new()
	context.jni_ref = weakref(jni)
	var runtime := MockRuntime.new()
	runtime.activity = activity
	runtime.context = context

	AndroidStoragePermission._test_jni = jni
	AndroidStoragePermission._test_runtime = runtime

	return {
		"jni": jni,
		"env": env,
		"version": version,
		"uri": uri,
		"intent_class": intent_class,
		"activity": activity,
		"context": context,
		"runtime": runtime,
	}


func _test_non_android_defaults() -> void:
	AndroidStoragePermission.reset_test_hooks()
	AndroidStoragePermission._test_is_android = false
	assert(AndroidStoragePermission.has_external_storage_access())
	assert(not AndroidStoragePermission.request_external_storage_access())


func _test_android_11_or_newer() -> void:
	var mocks := _setup_android_mocks(33)
	var jni: MockJni = mocks.jni
	var env: MockEnv = mocks.env
	var version: MockVersion = mocks.version
	var activity: MockLauncher = mocks.activity
	var context: MockLauncher = mocks.context
	var runtime: MockRuntime = mocks.runtime

	# すでに許可されている場合は設定画面を開かない
	env.external_storage_manager = true
	assert(AndroidStoragePermission.has_external_storage_access())
	assert(not AndroidStoragePermission.request_external_storage_access())
	assert(activity.started_intents.is_empty())

	# Godot の JavaClassWrapper は jboolean を int (1/0) で返すため、1 のときも許可済み扱いになる
	env.external_storage_manager = 1
	assert(AndroidStoragePermission.has_external_storage_access())
	assert(not AndroidStoragePermission.request_external_storage_access())
	assert(activity.started_intents.is_empty())

	# 直前の他処理で残った Java 例外があっても wrap / get に引きずられず 1 を許可済みと判定できる
	jni.exception = "StaleException"
	assert(AndroidStoragePermission.has_external_storage_access())
	assert(not AndroidStoragePermission.request_external_storage_access())
	assert(activity.started_intents.is_empty())

	# jboolean の 0 は未許可扱いとなり、設定画面 Intent が発行される
	env.external_storage_manager = 0
	assert(not AndroidStoragePermission.has_external_storage_access())
	assert(AndroidStoragePermission.request_external_storage_access())
	assert(activity.started_intents.size() == 1)
	var zero_intent: MockIntent = activity.started_intents[0]
	assert(zero_intent.action == AndroidStoragePermission.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION)
	assert(zero_intent.data == "package:com.realm667.reticulatingsplines")
	activity.started_intents.clear()

	# 未許可の場合はアプリ専用の「すべてのファイルへのアクセス」画面を開く
	env.external_storage_manager = false
	assert(not AndroidStoragePermission.has_external_storage_access())
	assert(AndroidStoragePermission.request_external_storage_access())
	assert(activity.started_intents.size() == 1)
	var primary_intent: MockIntent = activity.started_intents[0]
	assert(primary_intent.action == AndroidStoragePermission.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION)
	assert(primary_intent.data == "package:com.realm667.reticulatingsplines")

	# 第1試行が失敗した場合は全般一覧画面へフォールバックする
	activity.started_intents.clear()
	context.started_intents.clear()
	activity.fail_actions = [AndroidStoragePermission.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION]
	context.fail_actions = [AndroidStoragePermission.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION]
	assert(AndroidStoragePermission.request_external_storage_access())
	assert(activity.started_intents.size() == 1)
	var fallback_intent: MockIntent = activity.started_intents[0]
	assert(fallback_intent.action == AndroidStoragePermission.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)

	# Activity が取得できない場合は ApplicationContext から NEW_TASK 付きで起動する
	activity.started_intents.clear()
	context.started_intents.clear()
	activity.fail_actions.clear()
	context.fail_actions.clear()
	runtime.activity = null
	assert(AndroidStoragePermission.request_external_storage_access())
	assert(context.started_intents.size() == 1)
	var context_intent: MockIntent = context.started_intents[0]
	assert(context_intent.action == AndroidStoragePermission.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION)
	assert(AndroidStoragePermission.FLAG_ACTIVITY_NEW_TASK in context_intent.flags)

	# SDK_INT == 0 かつ isExternalStorageManager が非真偽・非整数 (null) なら Android 10 以下へフォールバックする
	activity.started_intents.clear()
	context.started_intents.clear()
	version.SDK_INT = 0
	env.external_storage_manager = null
	AndroidStoragePermission._test_granted_permissions = PackedStringArray()
	assert(not AndroidStoragePermission.has_external_storage_access())
	AndroidStoragePermission._test_granted_permissions = PackedStringArray([
		AndroidStoragePermission.PERMISSION_READ_EXTERNAL_STORAGE,
	])
	assert(AndroidStoragePermission.has_external_storage_access())
	AndroidStoragePermission._test_granted_permissions = PackedStringArray()
	var fallback_requested := []
	AndroidStoragePermission._test_request_permission_hook = func(permission: String) -> void:
		fallback_requested.append(permission)
	assert(AndroidStoragePermission.request_external_storage_access())
	assert(fallback_requested == [AndroidStoragePermission.PERMISSION_READ_EXTERNAL_STORAGE])
	assert(activity.started_intents.is_empty() and context.started_intents.is_empty())


func _test_android_10_or_older() -> void:
	_setup_android_mocks(29)

	# 権限あり
	AndroidStoragePermission._test_granted_permissions = PackedStringArray([
		AndroidStoragePermission.PERMISSION_READ_EXTERNAL_STORAGE,
	])
	assert(AndroidStoragePermission.has_external_storage_access())
	assert(not AndroidStoragePermission.request_external_storage_access())

	# 権限なし -> READ_EXTERNAL_STORAGE をリクエスト
	AndroidStoragePermission._test_granted_permissions = PackedStringArray()
	var requested := []
	AndroidStoragePermission._test_request_permission_hook = func(permission: String) -> void:
		requested.append(permission)
	assert(not AndroidStoragePermission.has_external_storage_access())
	assert(AndroidStoragePermission.request_external_storage_access())
	assert(requested == [AndroidStoragePermission.PERMISSION_READ_EXTERNAL_STORAGE])


func _test_permission_guard() -> void:
	AndroidStoragePermission.reset_test_hooks()
	var state := {
		"request_count": 0,
		"granted": false,
		"refreshed": [],
	}
	var guard := AndroidStoragePermissionGuard.new()
	guard.request_permission_callback = func() -> bool:
		state.request_count += 1
		return not bool(state.granted)
	guard.has_permission_callback = func() -> bool:
		return bool(state.granted)
	guard.refresh_dialog_callback = func(dialog: FileDialog) -> void:
		state.refreshed.append(dialog)

	root.add_child(guard)
	await process_frame

	# ACCESS_USERDATA では権限リクエストを発行しない
	var user_dialog := FileDialog.new()
	user_dialog.exclusive = false
	user_dialog.access = FileDialog.ACCESS_USERDATA
	root.add_child(user_dialog)
	user_dialog.popup_centered(Vector2i(320, 240))
	await process_frame
	assert(state.request_count == 0)

	# ACCESS_FILESYSTEM では表示時に権限リクエストを発行する
	var fs_dialog := FileDialog.new()
	fs_dialog.exclusive = false
	fs_dialog.access = FileDialog.ACCESS_FILESYSTEM
	root.add_child(fs_dialog)
	fs_dialog.popup_centered(Vector2i(320, 240))
	await process_frame
	assert(state.request_count == 1)

	# 非表示の ACCESS_FILESYSTEM ダイアログはリフレッシュ対象にならない
	var hidden_fs_dialog := FileDialog.new()
	hidden_fs_dialog.exclusive = false
	hidden_fs_dialog.access = FileDialog.ACCESS_FILESYSTEM
	root.add_child(hidden_fs_dialog)
	await process_frame
	assert(state.request_count == 1)

	# reparent 後も重複して呼ばれない
	fs_dialog.hide()
	await process_frame
	var holder := Node.new()
	root.add_child(holder)
	fs_dialog.reparent(holder)
	fs_dialog.popup_centered(Vector2i(320, 240))
	await process_frame
	assert(state.request_count == 2)

	# 権限未付与のままフォーカス復帰してもリフレッシュしない
	guard.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	assert(state.refreshed.is_empty())

	# 権限付与後にフォーカス復帰すると表示中の ACCESS_FILESYSTEM ダイアログのみ 1 回リフレッシュする
	state.granted = true
	guard.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	assert(state.refreshed.size() == 1 and state.refreshed[0] == fs_dialog)

	# 2 回目のフォーカス復帰では二重リフレッシュしない
	guard.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	assert(state.refreshed.size() == 1)

	user_dialog.queue_free()
	fs_dialog.queue_free()
	hidden_fs_dialog.queue_free()
	holder.queue_free()
	guard.queue_free()
	await process_frame


func _test_import_prompt_flow() -> void:
	AndroidStoragePermission.reset_test_hooks()
	var temporary := ProjectSettings.globalize_path(
		"user://android-storage-perm-test-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	)
	assert(DirAccess.make_dir_recursive_absolute(temporary) == OK)
	var previous_env := OS.get_environment("OPENSC2K_GRAPHICS_PACK")
	OS.set_environment("OPENSC2K_GRAPHICS_PACK", temporary.path_join("missing-graphics"))

	var main := (load("res://main.tscn") as PackedScene).instantiate() as CityApplication
	main.set_script(preload("res://tests/support/app_fixture.gd").NoMenuApp)
	main.preferences.settings_path = temporary.path_join("settings.cfg")
	root.add_child(main)

	var started := Time.get_ticks_msec()
	while main.activity == null or main.reference_import_dialog == null or main.assets.original_import_prompt == null:
		assert(Time.get_ticks_msec() - started < 15000, "Startup timed out")
		await process_frame

	OS.set_environment("OPENSC2K_GRAPHICS_PACK", previous_env)
	main.set_process(false)

	var has_guard := false
	for child in main.get_children():
		if child is AndroidStoragePermissionGuard:
			has_guard = true
			break
	assert(has_guard, "Main application must attach AndroidStoragePermissionGuard")

	var request_state := {"count": 0}
	AndroidStoragePermission._test_request_override = func() -> bool:
		request_state.count += 1
		return true

	# 「いいえ」選択時は権限リクエストを発行しない
	main.assets.show_reference_import_dialog()
	assert(main.assets.original_import_prompt.visible)
	main.assets.original_import_prompt.get_cancel_button().pressed.emit()
	await process_frame
	assert(not main.reference_import_dialog.visible)
	assert(request_state.count == 0)

	# 「はい、有効にする」選択時はインポート画面を開き権限リクエストを発行する
	main.assets.show_reference_import_dialog()
	assert(main.assets.original_import_prompt.visible)
	main.assets.original_import_prompt.get_ok_button().pressed.emit()
	await process_frame
	assert(main.reference_import_dialog.visible)
	assert(request_state.count == 1)
	main.reference_import_dialog.hide()

	# 「はい」（有効化なし）選択時も同様にインポート画面を開き権限リクエストを発行する
	main.assets.show_reference_import_dialog()
	assert(main.assets.original_import_prompt.visible)
	main.assets.original_import_prompt.custom_action.emit(&"import")
	await process_frame
	assert(main.reference_import_dialog.visible)
	assert(request_state.count == 2)
	main.reference_import_dialog.hide()

	main.queue_free()
	await process_frame
	await process_frame
	OriginalGameInstaller.remove_tree(temporary)
