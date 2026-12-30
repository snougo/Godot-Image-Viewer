@tool
extends EditorPlugin

# 双击 FileSystem 面板中的图片资源时，弹出独立窗口查看图片（不包含 svg）。


# --- Constants ---

# 图片查看窗口脚本（通过预加载引用，不使用全局自定义类）。
const IMAGE_VIEWER_WINDOW := preload("res://addons/image_viewer/image_viewer_window.gd")

# 允许双击查看的图片扩展名（排除 svg）。
const SUPPORTED_EXTENSIONS: Array[String] = [
	"png", "jpg", "jpeg", "webp", "tga", "bmp", "dds", "ktx", "ktx2", "exr", "hdr", "pfm",
]

# 可直接从磁盘读取原图（绕过导入管线）的扩展名。
const DIRECT_LOAD_EXTENSIONS: Array[String] = ["png", "jpg", "jpeg", "webp", "tga", "bmp"]


# --- Private Vars ---

var _activation_sources: Array[Control] = []
var _open_windows: Array[Window] = []


# --- Built-in Functions ---

func _enter_tree() -> void:
	_connect_file_system_dock.call_deferred()


func _exit_tree() -> void:
	_disconnect_file_system_dock()
	_close_all_windows()


# --- Private Functions ---

# 找到 FileSystem 面板内部的树形/列表控件并连接「激活」信号。
func _connect_file_system_dock() -> void:
	var file_system_dock := EditorInterface.get_file_system_dock()
	if file_system_dock == null:
		push_warning("Image Viewer: 未能获取 FileSystem 面板。")
		return
	
	_activation_sources.clear()
	_collect_activation_sources(file_system_dock, _activation_sources)
	
	for source in _activation_sources:
		var tree := source as Tree
		if tree != null:
			if not tree.item_activated.is_connected(_on_tree_item_activated):
				tree.item_activated.connect(_on_tree_item_activated)
			continue
		
		var item_list := source as ItemList
		if item_list != null:
			if not item_list.item_activated.is_connected(_on_file_list_item_activated):
				item_list.item_activated.connect(_on_file_list_item_activated)


# 断开与 FileSystem 面板的信号连接。
func _disconnect_file_system_dock() -> void:
	for source in _activation_sources:
		if not is_instance_valid(source):
			continue
		
		var tree := source as Tree
		if tree != null:
			if tree.item_activated.is_connected(_on_tree_item_activated):
				tree.item_activated.disconnect(_on_tree_item_activated)
			continue
		
		var item_list := source as ItemList
		if item_list != null:
			if item_list.item_activated.is_connected(_on_file_list_item_activated):
				item_list.item_activated.disconnect(_on_file_list_item_activated)
	
	_activation_sources.clear()


# 递归收集面板内所有可触发「激活」的控件（Tree / ItemList）。
func _collect_activation_sources(p_node: Node, r_sources: Array[Control]) -> void:
	if p_node is Tree or p_node is ItemList:
		r_sources.append(p_node as Control)
	
	for child in p_node.get_children():
		_collect_activation_sources(child, r_sources)


# 打开当前选中项中的第一个图片。
func _open_selected_images() -> void:
	for path in EditorInterface.get_selected_paths():
		if _is_supported_image(path):
			_open_image_window(path)
			return


# 判断给定路径是否为可查看的图片文件。
func _is_supported_image(p_path: String) -> bool:
	if not p_path.begins_with("res://"):
		return false
	
	return SUPPORTED_EXTENSIONS.has(p_path.get_extension().to_lower())


# 创建查看窗口并显示图片。
func _open_image_window(p_path: String) -> void:
	var image := _load_image(p_path)
	if image == null:
		push_warning("Image Viewer: 无法加载图片 %s" % p_path)
		return
	
	var window = IMAGE_VIEWER_WINDOW.new()
	_open_windows.append(window)
	window.tree_exiting.connect(_on_window_tree_exiting.bind(window))
	EditorInterface.get_base_control().add_child(window)
	window.show_image(image, p_path.get_file(), p_path)


# 读取图片，优先使用磁盘上的原始文件（避免导入设置导致的分辨率缩减）。
func _load_image(p_path: String) -> Image:
	var absolute_path := ProjectSettings.globalize_path(p_path)
	if DIRECT_LOAD_EXTENSIONS.has(p_path.get_extension().to_lower()):
		# 必须传绝对路径：Image.load_from_file() 收到 res:// 会打印导出警告。
		var file_image := Image.load_from_file(absolute_path)
		if file_image != null and not file_image.is_empty():
			return file_image
	
	var resource := ResourceLoader.load(p_path)
	if resource is Texture2D:
		return (resource as Texture2D).get_image()
	
	return null


# 关闭所有已打开的查看窗口，避免内存泄漏。
func _close_all_windows() -> void:
	for window in _open_windows:
		if is_instance_valid(window):
			window.queue_free()
	
	_open_windows.clear()


# --- Signal Callbacks ---

func _on_tree_item_activated() -> void:
	_open_selected_images()


func _on_file_list_item_activated(_p_index: int) -> void:
	_open_selected_images()


func _on_window_tree_exiting(p_window: Window) -> void:
	_open_windows.erase(p_window)
