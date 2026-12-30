@tool
extends Window

# 独立的图片查看窗口。
# 图片随窗口大小缩放，并始终按自身宽高比等比显示（不足处留白）。
# 顶部提供工具栏，可用自由画笔 / 橡皮擦对图片进行批注，并覆盖保存回原图。


# --- Inner Classes ---


# 单条批注笔画。点坐标与宽度均以图片像素为单位。
class AnnotationStroke:
	var color: Color = Color.WHITE
	var width: float = 1.0
	var points: PackedVector2Array = PackedVector2Array()
	
	# 深拷贝一条笔画，用于撤销 / 重做快照。
	func duplicate_stroke() -> AnnotationStroke:
		var copied := AnnotationStroke.new()
		copied.color = color
		copied.width = width
		copied.points = points.duplicate()
		return copied


# 批注叠加层：按当前显示比例把图片坐标系下的笔画绘制出来。
class AnnotationLayer extends Control:
	# 对应图片的像素尺寸。
	var image_size: Vector2 = Vector2.ONE
	# 全部笔画。
	var strokes: Array[AnnotationStroke] = []
	# 是否显示跟随鼠标的尺寸指示圈。
	var cursor_visible: bool = false
	# 指示圈圆心（控件局部坐标）。
	var cursor_screen_pos: Vector2 = Vector2.ZERO
	# 指示圈半径（屏幕像素）。
	var cursor_screen_radius: float = 0.0
	
	# 计算图片在控件内实际显示的矩形（等比居中，与 TextureRect 的 KEEP_ASPECT_CENTERED 一致）。
	func get_display_rect() -> Rect2:
		if image_size.x <= 0.0 or image_size.y <= 0.0:
			return Rect2(Vector2.ZERO, size)
		var fit_scale := minf(size.x / image_size.x, size.y / image_size.y)
		var display_size := image_size * fit_scale
		var offset := (size - display_size) * 0.5
		return Rect2(offset, display_size)
	
	# 控件局部坐标 → 图片像素坐标。
	func screen_to_image(p_screen_pos: Vector2) -> Vector2:
		if image_size.x <= 0.0:
			return Vector2.ZERO
		var rect := get_display_rect()
		var display_scale := rect.size.x / image_size.x
		if display_scale <= 0.0:
			return Vector2.ZERO
		return (p_screen_pos - rect.position) / display_scale
	
	# 图片像素坐标是否落在图片范围内。
	func is_inside_image(p_image_pos: Vector2) -> bool:
		return Rect2(Vector2.ZERO, image_size).has_point(p_image_pos)
	
	func _draw() -> void:
		var rect := get_display_rect()
		if rect.size.x <= 0.0:
			return
		var display_scale := rect.size.x / image_size.x
		for stroke in strokes:
			if stroke.points.is_empty():
				continue
			var screen_points := PackedVector2Array()
			screen_points.resize(stroke.points.size())
			for i in stroke.points.size():
				screen_points[i] = rect.position + stroke.points[i] * display_scale
			var screen_width := maxf(stroke.width * display_scale, 1.0)
			if screen_points.size() >= 2:
				draw_polyline(screen_points, stroke.color, screen_width, true)
			for point in screen_points:
				draw_circle(point, screen_width * 0.5, stroke.color)
		
		if cursor_visible and cursor_screen_radius > 0.0:
			var cursor_radius := maxf(cursor_screen_radius, 1.0)
			draw_arc(cursor_screen_pos, cursor_radius, 0.0, TAU, 48, Color(0, 0, 0, 0.55), 3.0, true)
			draw_arc(cursor_screen_pos, cursor_radius, 0.0, TAU, 48, Color(1, 1, 1, 0.95), 1.5, true)


# --- Constants ---

# 内容区背景色（纯浅灰）。
const BACKGROUND_COLOR := Color(0.33, 0.385, 0.424)
# 初始窗口大小相对于参考窗口大小的比例上限。
const INITIAL_SIZE_RATIO := 0.7
# 窗口最小尺寸。
const MINIMUM_SIZE := Vector2i(240, 180)
# 默认画笔颜色。
const DEFAULT_BRUSH_COLOR := Color(1.0, 0.35, 0.35)
# 默认画笔粗细（屏幕像素）。
const DEFAULT_BRUSH_SIZE := 6.0
# 默认橡皮擦粗细（屏幕像素）。
const DEFAULT_ERASER_SIZE := 24.0
# 覆盖保存 JPEG / WebP 时的质量。
const SAVE_QUALITY := 0.92
# 支持覆盖保存的图片扩展名（对应 Image 的 save_* 方法）。
const SAVABLE_EXTENSIONS: Array[String] = ["png", "jpg", "jpeg", "webp"]
# 工具栏按钮「已启用 / 按下」时的强调底色。
const BUTTON_ACTIVE_COLOR := Color(0.24, 0.62, 0.94)
# 工具栏按钮「已启用 / 按下」时的边框色。
const BUTTON_ACTIVE_BORDER_COLOR := Color(0.6, 0.85, 1.0)


# --- Enums ---

# 当前批注工具。
enum Tool {
	NONE,
	BRUSH,
	ERASER,
}


# --- Private Vars ---

# 内容控件。直接挂在 Window 下的 Control 不会在「程序化设定窗口尺寸」时自动重排，
# 因此保持引用，由 _update_content_layout() 显式同步尺寸。
var _root: VBoxContainer = null
var _toolbar_panel: PanelContainer = null
var _content: Control = null
var _background: ColorRect = null
var _texture_rect: TextureRect = null
var _annotation_layer: AnnotationLayer = null

# 工具栏控件。
var _brush_button: Button = null
var _eraser_button: Button = null
var _color_picker: ColorPickerButton = null
var _size_spin: SpinBox = null
var _undo_button: Button = null
var _redo_button: Button = null
var _clear_button: Button = null
var _save_button: Button = null

# 当前图片与文件信息。
var _image: Image = null
var _image_size: Vector2 = Vector2.ZERO
var _file_path: String = ""

# 当前工具与手势状态。
var _tool: int = Tool.NONE
var _is_stroking: bool = false
var _current_stroke: AnnotationStroke = null
var _gesture_before: Array[AnnotationStroke] = []
var _gesture_changed: bool = false

# 画笔与橡皮各自的粗细（屏幕像素）。
var _brush_size_px: float = DEFAULT_BRUSH_SIZE
var _eraser_size_px: float = DEFAULT_ERASER_SIZE
# 正在程序化同步粗细控件时，忽略其 value_changed 回调。
var _is_syncing_size: bool = false

# 撤销 / 重做栈（每个元素都是一份批注快照）。
var _undo_stack: Array = []
var _redo_stack: Array = []

# 保存进行中标记（防重入）。
var _is_saving: bool = false

# 用户已请求关闭：日志用「首个渲染刷新」尚未收尾时不能立刻释放。
var _is_closing: bool = false
# 首个渲染刷新协程是否仍在运行。
var _is_refreshing_after_show: bool = false


# --- Built-in Functions ---

func _init() -> void:
	# Window 的 visible 默认为 true，而 force_native 只在窗口未显示时才允许修改，
	# 因此必须先隐藏，等内容就绪后由 show_image() 统一显示。
	visible = false
	force_native = true
	always_on_top = true
	min_size = MINIMUM_SIZE
	close_requested.connect(_on_close_requested)
	size_changed.connect(_update_content_layout)


# --- Public Functions ---

# 使用指定图片初始化内容并显示窗口。
# [param p_image]: 要查看的图片。
# [param p_file_name]: 显示在标题栏中的文件名。
# [param p_file_path]: 图片在项目内的路径（用于覆盖保存）。
func show_image(p_image: Image, p_file_name: String, p_file_path: String) -> void:
	_image = p_image
	_image_size = Vector2(p_image.get_size())
	_file_path = p_file_path
	_build_content(p_image)
	title = "%s  (%d × %d)" % [p_file_name, p_image.get_width(), p_image.get_height()]
	var target_size := _apply_initial_size(p_image)
	_update_content_layout()
	show()
	grab_focus()
	_refresh_after_show(target_size)


# --- Private Functions ---

# 构建窗口内容：顶部工具栏 + 下方图片显示区（背景 / 图片 / 批注层）。
func _build_content(p_image: Image) -> void:
	_root = VBoxContainer.new()
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	
	_toolbar_panel = PanelContainer.new()
	_root.add_child(_toolbar_panel)
	var toolbar_box := HBoxContainer.new()
	_toolbar_panel.add_child(toolbar_box)
	
	_content = Control.new()
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root.add_child(_content)
	
	_background = ColorRect.new()
	_background.color = BACKGROUND_COLOR
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(_background)
	_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	
	_texture_rect = TextureRect.new()
	_texture_rect.texture = ImageTexture.create_from_image(p_image)
	_texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(_texture_rect)
	_texture_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	
	_annotation_layer = AnnotationLayer.new()
	_annotation_layer.image_size = _image_size
	_annotation_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_annotation_layer.gui_input.connect(_on_annotation_gui_input)
	_annotation_layer.mouse_exited.connect(_on_annotation_mouse_exited)
	_content.add_child(_annotation_layer)
	_annotation_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_annotation_layer.resized.connect(_annotation_layer.queue_redraw)
	
	# 工具栏放在批注层之后构建，因为按钮状态更新依赖批注层已经存在。
	_build_toolbar(toolbar_box)
	
	var toolbar_min := _toolbar_panel.get_combined_minimum_size()
	min_size = Vector2i(maxi(MINIMUM_SIZE.x, int(toolbar_min.x)), MINIMUM_SIZE.y)


# 构建顶部工具栏：画笔 / 橡皮 + 颜色 + 粗细 + 撤销 / 重做 / 清空 + 覆盖保存。
func _build_toolbar(p_box: HBoxContainer) -> void:
	_brush_button = Button.new()
	_brush_button.text = "Brush"
	_brush_button.toggle_mode = true
	_brush_button.tooltip_text = "Enable freehand brush annotation"
	_brush_button.toggled.connect(_on_brush_button_toggled)
	_apply_toolbar_button_style(_brush_button)
	p_box.add_child(_brush_button)
	
	_eraser_button = Button.new()
	_eraser_button.text = "Eraser"
	_eraser_button.toggle_mode = true
	_eraser_button.tooltip_text = "Erase drawn annotations"
	_eraser_button.toggled.connect(_on_eraser_button_toggled)
	_apply_toolbar_button_style(_eraser_button)
	p_box.add_child(_eraser_button)
	
	p_box.add_child(VSeparator.new())
	
	_color_picker = ColorPickerButton.new()
	_color_picker.color = DEFAULT_BRUSH_COLOR
	_color_picker.edit_alpha = true
	_color_picker.custom_minimum_size = Vector2(48, 0)
	_color_picker.tooltip_text = "Brush color"
	p_box.add_child(_color_picker)
	
	var size_label := Label.new()
	size_label.text = "Size"
	p_box.add_child(size_label)
	
	_size_spin = SpinBox.new()
	_size_spin.min_value = 1.0
	_size_spin.max_value = 64.0
	_size_spin.step = 1.0
	_size_spin.value = _brush_size_px
	_size_spin.suffix = "px"
	_size_spin.custom_minimum_size = Vector2(84, 0)
	_size_spin.tooltip_text = "Size of the active tool in screen pixels (brush and eraser keep separate sizes)"
	_size_spin.value_changed.connect(_on_size_changed)
	p_box.add_child(_size_spin)
	
	p_box.add_child(VSeparator.new())
	
	_undo_button = Button.new()
	_undo_button.text = "Undo"
	_undo_button.pressed.connect(_undo)
	_apply_toolbar_button_style(_undo_button)
	p_box.add_child(_undo_button)
	
	_redo_button = Button.new()
	_redo_button.text = "Redo"
	_redo_button.pressed.connect(_redo)
	_apply_toolbar_button_style(_redo_button)
	p_box.add_child(_redo_button)
	
	_clear_button = Button.new()
	_clear_button.text = "Clear"
	_clear_button.pressed.connect(_clear_annotations)
	_apply_toolbar_button_style(_clear_button)
	p_box.add_child(_clear_button)
	
	p_box.add_child(VSeparator.new())
	
	_save_button = Button.new()
	_save_button.text = "Apply"
	_save_button.tooltip_text = "Composite annotations onto the image and overwrite the original file"
	_save_button.pressed.connect(_on_save_pressed)
	_apply_toolbar_button_style(_save_button)
	p_box.add_child(_save_button)
	
	_update_history_buttons()


# 让根容器铺满整个窗口（窗口尺寸变化时同步刷新）。
func _update_content_layout() -> void:
	if _root == null:
		return
	
	_root.position = Vector2.ZERO
	_root.size = Vector2(size)


# 给工具栏按钮套用统一的自定义样式，让「已启用 / 按下」状态更醒目。
func _apply_toolbar_button_style(p_button: Button) -> void:
	p_button.add_theme_stylebox_override("normal", _make_button_stylebox(Color(1, 1, 1, 0.06), Color(1, 1, 1, 0.18), 1))
	p_button.add_theme_stylebox_override("hover", _make_button_stylebox(Color(1, 1, 1, 0.14), Color(1, 1, 1, 0.35), 1))
	p_button.add_theme_stylebox_override("pressed", _make_button_stylebox(BUTTON_ACTIVE_COLOR, BUTTON_ACTIVE_BORDER_COLOR, 2))
	p_button.add_theme_stylebox_override("hover_pressed", _make_button_stylebox(BUTTON_ACTIVE_COLOR.lightened(0.12), BUTTON_ACTIVE_BORDER_COLOR, 2))
	p_button.add_theme_stylebox_override("disabled", _make_button_stylebox(Color(1, 1, 1, 0.03), Color(1, 1, 1, 0.08), 1))
	
	p_button.add_theme_color_override("font_color", Color(0.88, 0.9, 0.92))
	p_button.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	p_button.add_theme_color_override("font_pressed_color", Color(1, 1, 1))
	p_button.add_theme_color_override("font_hover_pressed_color", Color(1, 1, 1))
	p_button.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.35))


# 生成一个圆角按钮样式盒（各状态使用相同内边距，避免切换状态时按钮尺寸跳动）。
func _make_button_stylebox(p_background: Color, p_border: Color, p_border_width: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = p_background
	box.border_color = p_border
	box.set_border_width_all(p_border_width)
	box.set_corner_radius_all(4)
	box.content_margin_left = 10.0
	box.content_margin_right = 10.0
	box.content_margin_top = 4.0
	box.content_margin_bottom = 4.0
	return box


# --- 批注绘制相关 ---

# 当前图片在查看区域内的显示缩放（屏幕像素 / 图片像素）。
func _get_display_scale() -> float:
	var rect := _annotation_layer.get_display_rect()
	if rect.size.x <= 0.0 or _image_size.x <= 0.0:
		return 1.0
	
	return rect.size.x / _image_size.x


# 生成一份当前批注的深拷贝快照。
func _snapshot_strokes() -> Array[AnnotationStroke]:
	var snapshot: Array[AnnotationStroke] = []
	for stroke in _annotation_layer.strokes:
		snapshot.append(stroke.duplicate_stroke())
	
	return snapshot


# 开始一次绘制 / 擦除手势。
func _begin_gesture(p_local_pos: Vector2) -> void:
	if _is_stroking:
		_end_gesture()
	
	_gesture_before = _snapshot_strokes()
	_gesture_changed = false
	_is_stroking = true
	var image_pos := _annotation_layer.screen_to_image(p_local_pos)
	
	if _tool == Tool.BRUSH:
		_current_stroke = AnnotationStroke.new()
		_current_stroke.color = _color_picker.color
		_current_stroke.width = _brush_size_px / _get_display_scale()
		
		if _annotation_layer.is_inside_image(image_pos):
			_current_stroke.points.append(image_pos)
			_gesture_changed = true
		
		_annotation_layer.strokes.append(_current_stroke)
		_annotation_layer.queue_redraw()
	
	elif _tool == Tool.ERASER:
		if _erase_at(image_pos):
			_gesture_changed = true


# 手势进行中：画笔追加点，橡皮擦除。
func _continue_gesture(p_local_pos: Vector2) -> void:
	var image_pos := _annotation_layer.screen_to_image(p_local_pos)
	
	if _tool == Tool.BRUSH:
		if _current_stroke == null:
			return
		if not _annotation_layer.is_inside_image(image_pos):
			return
		
		_current_stroke.points.append(image_pos)
		_gesture_changed = true
		_annotation_layer.queue_redraw()
	
	elif _tool == Tool.ERASER:
		if _erase_at(image_pos):
			_gesture_changed = true


# 结束一次手势：丢弃空笔画并在有改动时记录撤销快照。
func _end_gesture() -> void:
	if not _is_stroking:
		return
	
	_is_stroking = false
	
	if _current_stroke != null:
		if _current_stroke.points.is_empty():
			_annotation_layer.strokes.erase(_current_stroke)
		_current_stroke = null
	
	if _gesture_changed:
		_undo_stack.append(_gesture_before)
		_redo_stack.clear()
	
	_gesture_changed = false
	_annotation_layer.queue_redraw()
	_update_history_buttons()


# 在指定图片像素位置做一次擦除（用圆形橡皮裁剪笔画，圆内的线段会被去掉）。
func _erase_at(p_image_pos: Vector2) -> bool:
	var radius := _eraser_size_px * 0.5 / _get_display_scale()
	var is_removed := false
	var result: Array[AnnotationStroke] = []
	
	for stroke in _annotation_layer.strokes:
		var erased := _erase_stroke_against_circle(stroke.points, p_image_pos, radius)
		if not erased["removed"]:
			result.append(stroke)
			continue
		
		is_removed = true
		
		for polyline in erased["polylines"]:
			var new_stroke := AnnotationStroke.new()
			new_stroke.color = stroke.color
			new_stroke.width = stroke.width
			new_stroke.points = polyline
			result.append(new_stroke)
	
	if is_removed:
		_annotation_layer.strokes = result
		_annotation_layer.queue_redraw()
	
	return is_removed


# 用圆形裁剪一条折线，返回圆外的保留折线（可能被拆成多段）。
# 返回 { "polylines": Array[PackedVector2Array], "removed": bool }。
func _erase_stroke_against_circle(p_points: PackedVector2Array, p_center: Vector2, p_radius: float) -> Dictionary:
	var polylines: Array[PackedVector2Array] = []
	if p_points.is_empty():
		return {"polylines": polylines, "removed": false}
	
	if p_points.size() == 1:
		if p_points[0].distance_to(p_center) <= p_radius:
			return {"polylines": polylines, "removed": true}
		polylines.append(p_points)
		return {"polylines": polylines, "removed": false}
	
	var removed := false
	var current := PackedVector2Array()
	
	for i in range(p_points.size() - 1):
		var segment_start := p_points[i]
		var segment_end := p_points[i + 1]
		var params := _get_circle_segment_params(segment_start, segment_end, p_center, p_radius)
		
		for j in range(params.size() - 1):
			var t_a := params[j]
			var t_b := params[j + 1]
			if t_b - t_a <= 0.0001:
				continue
			
			var point_a := segment_start.lerp(segment_end, t_a)
			var point_b := segment_start.lerp(segment_end, t_b)
			var mid := segment_start.lerp(segment_end, (t_a + t_b) * 0.5)
			
			if mid.distance_to(p_center) > p_radius:
				# 这一段在圆外，保留。
				if current.size() > 0 and current[current.size() - 1].is_equal_approx(point_a):
					current.append(point_b)
				else:
					if current.size() > 0:
						polylines.append(current)
					current = PackedVector2Array()
					current.append(point_a)
					current.append(point_b)
			else:
				removed = true
				if current.size() > 0:
					polylines.append(current)
					current = PackedVector2Array()
	
	if current.size() > 0:
		polylines.append(current)
	
	return {"polylines": polylines, "removed": removed}


# 求线段与圆的交点参数 t（0~1），返回值按升序排列并包含 0 与 1。
func _get_circle_segment_params(p_a: Vector2, p_b: Vector2, p_center: Vector2, p_radius: float) -> Array[float]:
	var params: Array[float] = [0.0, 1.0]
	var direction := p_b - p_a
	
	var a_coef := direction.dot(direction)
	if a_coef > 0.0:
		var to_center := p_a - p_center
		var b_coef := 2.0 * direction.dot(to_center)
		var c_coef := to_center.dot(to_center) - p_radius * p_radius
		
		var discriminant := b_coef * b_coef - 4.0 * a_coef * c_coef
		if discriminant >= 0.0:
			var sqrt_disc := sqrt(discriminant)
			var t1 := (-b_coef - sqrt_disc) / (2.0 * a_coef)
			var t2 := (-b_coef + sqrt_disc) / (2.0 * a_coef)
			if t1 > 0.0 and t1 < 1.0:
				params.append(t1)
			if t2 > 0.0 and t2 < 1.0:
				params.append(t2)
	
	params.sort()
	return params


# --- 撤销 / 重做 / 清空 ---

func _undo() -> void:
	if _undo_stack.is_empty():
		return
	
	_end_gesture()
	_redo_stack.append(_snapshot_strokes())
	_annotation_layer.strokes = _undo_stack.pop_back()
	_annotation_layer.queue_redraw()
	_update_history_buttons()


func _redo() -> void:
	if _redo_stack.is_empty():
		return
	
	_end_gesture()
	_undo_stack.append(_snapshot_strokes())
	_annotation_layer.strokes = _redo_stack.pop_back()
	_annotation_layer.queue_redraw()
	_update_history_buttons()


func _clear_annotations() -> void:
	if _annotation_layer.strokes.is_empty():
		return
	
	_undo_stack.append(_snapshot_strokes())
	_redo_stack.clear()
	_annotation_layer.strokes.clear()
	_annotation_layer.queue_redraw()
	_update_history_buttons()


# 刷新工具栏按钮的可用状态。
func _update_history_buttons() -> void:
	if _save_button == null:
		return
	
	_undo_button.disabled = _undo_stack.is_empty()
	_redo_button.disabled = _redo_stack.is_empty()
	_clear_button.disabled = _annotation_layer.strokes.is_empty()
	
	var can_save := _is_savable_extension() and not _annotation_layer.strokes.is_empty()
	
	_save_button.disabled = _is_saving or not can_save


# --- 工具与尺寸 ---

# 切换当前批注工具，并控制批注层是否接管鼠标。
func _set_tool(p_tool: int) -> void:
	_tool = p_tool
	
	if _annotation_layer == null:
		return
	
	if _tool == Tool.NONE:
		_annotation_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	else:
		_annotation_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	
	_sync_size_spin_to_tool()


# 让工具栏的粗细控件显示「当前工具」对应的尺寸。
func _sync_size_spin_to_tool() -> void:
	if _size_spin == null:
		return
	
	_is_syncing_size = true
	
	if _tool == Tool.ERASER:
		_size_spin.value = _eraser_size_px
	else:
		_size_spin.value = _brush_size_px
	
	_is_syncing_size = false
	_update_cursor_indicator()


# 粗细控件变化时，写回当前工具对应的尺寸。
func _on_size_changed(p_value: float) -> void:
	if _is_syncing_size:
		return
	
	if _tool == Tool.ERASER:
		_eraser_size_px = p_value
	else:
		_brush_size_px = p_value
	
	_update_cursor_indicator()


# 刷新跟随鼠标的画笔 / 橡皮尺寸指示圈。
func _update_cursor_indicator() -> void:
	if _annotation_layer == null:
		return
	
	if _tool == Tool.NONE:
		_annotation_layer.cursor_visible = false
	else:
		var active_size := _eraser_size_px if _tool == Tool.ERASER else _brush_size_px
		_annotation_layer.cursor_screen_radius = active_size * 0.5
	
	_annotation_layer.queue_redraw()


# --- 覆盖保存 ---

# 当前文件扩展名是否支持覆盖保存。
func _is_savable_extension() -> bool:
	return SAVABLE_EXTENSIONS.has(_file_path.get_extension().to_lower())


# 把批注合成进图片并覆盖写回原文件，随后触发文件系统重新扫描。
func _save_annotations() -> void:
	var baked := await _bake_annotations(_image)
	if baked == null:
		push_warning("Image Viewer: 批注合成失败。")
		return
	
	var err := _write_image(baked)
	if err != OK:
		push_warning("Image Viewer: 保存图片失败（错误码 %d）。" % err)
		return
	
	_image = baked
	_texture_rect.texture = ImageTexture.create_from_image(baked)
	_annotation_layer.strokes.clear()
	_undo_stack.clear()
	_redo_stack.clear()
	_annotation_layer.queue_redraw()
	
	if Engine.is_editor_hint():
		var filesystem := EditorInterface.get_resource_filesystem()
		if filesystem != null:
			filesystem.scan()


# 用离屏 SubViewport 把批注按图片分辨率渲染出来，再叠加到原图副本上。
func _bake_annotations(p_image: Image) -> Image:
	var result := p_image.duplicate() as Image
	result.convert(Image.FORMAT_RGBA8)
	
	var image_size := p_image.get_size()
	var viewport := SubViewport.new()
	viewport.size = image_size
	viewport.transparent_bg = true
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	
	var layer := AnnotationLayer.new()
	layer.image_size = Vector2(image_size)
	layer.size = Vector2(image_size)
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.strokes = _snapshot_strokes()
	viewport.add_child(layer)
	layer.queue_redraw()
	
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	
	var overlay := viewport.get_texture().get_image()
	viewport.queue_free()
	
	if overlay == null or overlay.is_empty():
		return null
	
	overlay.convert(Image.FORMAT_RGBA8)
	result.blend_rect(overlay, Rect2i(Vector2i.ZERO, image_size), Vector2i.ZERO)
	return result


# 按原文件扩展名选择合适的保存方式覆盖写回。
func _write_image(p_image: Image) -> Error:
	var absolute_path := ProjectSettings.globalize_path(_file_path)
	var extension := _file_path.get_extension().to_lower()
	
	match extension:
		"png":
			return p_image.save_png(absolute_path)
		"jpg", "jpeg":
			var rgb_image := p_image.duplicate() as Image
			rgb_image.convert(Image.FORMAT_RGB8)
			return rgb_image.save_jpg(absolute_path, SAVE_QUALITY)
		"webp":
			return p_image.save_webp(absolute_path, false, SAVE_QUALITY)
	
	return ERR_UNAVAILABLE


# 原生子窗口首次呈现时不会绘制自身内容（表现为只显示窗口底色），
# 必须在「窗口已显示之后」再经历一次真实的尺寸变更才会刷新。
# 注意：必须跨帧——同一帧内与窗口创建/显示合并的尺寸变更不生效。
# 这里在首帧之后做一次 1 像素的尺寸往返，等价于自动帮用户拖拽一下窗口边缘。
func _refresh_after_show(p_target_size: Vector2i) -> void:
	_is_refreshing_after_show = true
	await get_tree().process_frame
	size = p_target_size + Vector2i(1, 1)
	_update_content_layout()
	await get_tree().process_frame
	size = p_target_size
	_update_content_layout()
	_is_refreshing_after_show = false
	
	# 协程期间收到关闭请求时，此处才安全释放：
	# 若在协程挂起期间销毁实例，恢复时会访问已释放的对象并报错。
	if _is_closing:
		queue_free()


# 按图片比例计算并应用初始窗口大小，返回最终尺寸。
func _apply_initial_size(p_image: Image) -> Vector2i:
	var image_size := Vector2(p_image.get_width(), p_image.get_height())
	var reference_window := _get_reference_window()
	var reference_size := Vector2(reference_window.size) if reference_window != null else Vector2(DisplayServer.screen_get_size())
	var limit := reference_size * INITIAL_SIZE_RATIO
	var fit_scale := minf(1.0, minf(limit.x / image_size.x, limit.y / image_size.y))
	var target_size := (image_size * fit_scale).round()
	target_size.x = maxf(target_size.x, float(min_size.x))
	target_size.y = maxf(target_size.y, float(min_size.y))
	var applied_size := Vector2i(target_size)
	size = applied_size
	_center_on(reference_window)
	return applied_size


# 获取用于计算初始大小的参考窗口（编辑器主窗口）。
func _get_reference_window() -> Window:
	var parent := get_parent()
	if parent == null:
		return null
	
	var parent_window := parent.get_window()
	if parent_window == null or parent_window == self:
		return null
	
	return parent_window


# 将本窗口居中于参考窗口；参考窗口不可用时退回到屏幕居中。
func _center_on(p_reference_window: Window) -> void:
	if p_reference_window == null:
		move_to_center()
		return
	
	position = p_reference_window.position + (p_reference_window.size - size) / 2


# --- Signal Callbacks ---

func _on_close_requested() -> void:
	_is_closing = true
	# 先隐藏，让用户立刻看到关闭效果；真正的释放等刷新协程收尾后再做。
	hide()
	if _is_refreshing_after_show:
		return
	
	queue_free()


func _on_brush_button_toggled(p_pressed: bool) -> void:
	if p_pressed:
		if _eraser_button.button_pressed:
			_eraser_button.button_pressed = false
		_set_tool(Tool.BRUSH)
	elif _tool == Tool.BRUSH:
		_set_tool(Tool.NONE)


func _on_eraser_button_toggled(p_pressed: bool) -> void:
	if p_pressed:
		if _brush_button.button_pressed:
			_brush_button.button_pressed = false
		_set_tool(Tool.ERASER)
	elif _tool == Tool.ERASER:
		_set_tool(Tool.NONE)


func _on_annotation_gui_input(p_event: InputEvent) -> void:
	if _tool == Tool.NONE:
		return
	
	if p_event is InputEventMouseButton:
		var mouse_button := p_event as InputEventMouseButton
		if mouse_button.button_index != MOUSE_BUTTON_LEFT:
			return
		
		if mouse_button.pressed:
			_begin_gesture(mouse_button.position)
		else:
			_end_gesture()
	elif p_event is InputEventMouseMotion:
		var motion := p_event as InputEventMouseMotion
		_annotation_layer.cursor_screen_pos = motion.position
		_annotation_layer.cursor_visible = true
		
		if _is_stroking:
			_continue_gesture(motion.position)
		_update_cursor_indicator()


func _on_annotation_mouse_exited() -> void:
	if _annotation_layer == null:
		return
	
	_annotation_layer.cursor_visible = false
	_annotation_layer.queue_redraw()


func _on_save_pressed() -> void:
	if _is_saving:
		return
	if _annotation_layer.strokes.is_empty():
		return
	if not _is_savable_extension():
		push_warning("Image Viewer: 当前格式（.%s）不支持覆盖保存，仅支持 png / jpg / webp。" % _file_path.get_extension())
		return
	
	_is_saving = true
	_update_history_buttons()
	await _save_annotations()
	_is_saving = false
	_update_history_buttons()
