class_name AndroidStoragePermissionGuard
extends Node
## シーンツリー上の FileDialog を監視し、表示時に外部ストレージ権限を確認して復帰後に一覧を更新する。

var request_permission_callback: Callable = AndroidStoragePermission.request_external_storage_access
var has_permission_callback: Callable = AndroidStoragePermission.has_external_storage_access
var refresh_dialog_callback: Callable = _default_refresh_dialog

var _observed_dialogs: Array[FileDialog] = []
var _pending_refresh := false


func _ready() -> void:
	var tree := get_tree()
	tree.node_added.connect(_node_added)
	_attach_existing(tree.root)


func _attach_existing(node: Node) -> void:
	if node == null:
		return

	if node is FileDialog:
		_observe_dialog(node as FileDialog)

	for child in node.get_children():
		_attach_existing(child)


func _node_added(node: Node) -> void:
	if node is FileDialog:
		_observe_dialog(node as FileDialog)


func _observe_dialog(dialog: FileDialog) -> void:
	var on_visibility := _on_dialog_visibility_changed.bind(dialog)

	if not dialog.visibility_changed.is_connected(on_visibility):
		dialog.visibility_changed.connect(on_visibility)

	var on_exiting := _on_dialog_exiting.bind(dialog)

	if not dialog.tree_exiting.is_connected(on_exiting):
		dialog.tree_exiting.connect(on_exiting)

	if dialog not in _observed_dialogs:
		_observed_dialogs.append(dialog)


func _on_dialog_exiting(dialog: FileDialog) -> void:
	_observed_dialogs.erase(dialog)


func _on_dialog_visibility_changed(dialog: FileDialog) -> void:
	if not is_instance_valid(dialog) or not dialog.visible:
		return

	if dialog.access != FileDialog.ACCESS_FILESYSTEM:
		return

	if request_permission_callback.is_valid() and bool(request_permission_callback.call()):
		_pending_refresh = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_APPLICATION_RESUMED:
		_refresh_visible_dialogs()


func _refresh_visible_dialogs() -> void:
	if not _pending_refresh:
		return

	if has_permission_callback.is_valid() and not bool(has_permission_callback.call()):
		return

	_pending_refresh = false
	var active_dialogs: Array[FileDialog] = []

	for dialog in _observed_dialogs:
		if not is_instance_valid(dialog):
			continue

		active_dialogs.append(dialog)

		if dialog.visible and dialog.access == FileDialog.ACCESS_FILESYSTEM and refresh_dialog_callback.is_valid():
			refresh_dialog_callback.call(dialog)

	_observed_dialogs = active_dialogs


static func _default_refresh_dialog(dialog: FileDialog) -> void:
	dialog.invalidate()
