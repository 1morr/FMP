import 'package:flutter/services.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/library/playlists.dart'
    show playlistNameLength, playlistNameOf;
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 就地打歌單的名字（決定 0172）：一出現游標就在裡面。↩ 是好了，Esc 是取消；點別的
/// 地方時有打字就算好了，沒有就取消。
class NameField extends StatefulWidget {
  const NameField({
    super.key,
    required this.hint,
    required this.onDone,
    this.initial = '',
    this.onGlass = false,
  }) : style = null,
       maxLines = 1,
       textAlign = TextAlign.start;

  /// 沒有自己的框，字和 [style] 一樣大：歌單頁的標題。
  const NameField.bare({
    super.key,
    required this.hint,
    required this.onDone,
    required TextStyle this.style,
    this.initial = '',
    this.maxLines = 1,
    this.textAlign = TextAlign.start,
  }) : onGlass = false;

  final String hint;
  final String initial;

  /// 只叫一次：整理好的名稱（[playlistNameOf]，↩ 時可以是空的），取消是 null。
  final ValueChanged<String?> onDone;

  /// 在側欄或選單的玻璃上。
  final bool onGlass;
  final TextStyle? style;
  final int maxLines;
  final TextAlign textAlign;

  /// 在 [onDone] 裡問：是不是因為焦點移到別的地方才結束的。是的話別把它搶回來。
  static bool get leftForAnother {
    final focus = FocusManager.instance.primaryFocus;
    return focus is! FocusScopeNode &&
        focus?.context != null &&
        focus!.context!.findAncestorStateOfType<NameFieldState>() == null;
  }

  static double heightOf({required bool touch}) => touch ? 36 : 28;

  @override
  State<NameField> createState() => NameFieldState();
}

class NameFieldState extends State<NameField> {
  late final _text = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  final _focus = FocusNode(debugLabel: 'playlist name');
  bool _had = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _had = true;
      return;
    }
    // 切到別的 App 時焦點也會不見，回來再接著打。
    final app = WidgetsBinding.instance.lifecycleState;
    if (!_had || app != null && app != AppLifecycleState.resumed) return;
    final name = playlistNameOf(_text.text);
    _finish(name.isEmpty ? null : name);
  }

  void _finish(String? name) {
    if (_done || !mounted) return;
    _done = true;
    widget.onDone(name);
  }

  /// 好了；給旁邊的打勾鈕用。
  void submit() => _finish(playlistNameOf(_text.text));

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    final ink = widget.onGlass ? colors.glassInk : colors.label;
    final bare = widget.style;
    final style =
        bare ??
        TextStyle(fontSize: touch ? 16 : 13, letterSpacing: 0, color: ink);
    final height = NameField.heightOf(touch: touch);
    final field = TextField(
      controller: _text,
      focusNode: _focus,
      // 換行的長標題按 ↩ 也是好了，不是多一行。
      keyboardType: TextInputType.text,
      textInputAction: TextInputAction.done,
      minLines: 1,
      maxLines: widget.maxLines,
      textAlign: widget.textAlign,
      inputFormatters: [LengthLimitingTextInputFormatter(playlistNameLength)],
      onEditingComplete: submit,
      onTapOutside: (_) => _focus.unfocus(),
      style: style,
      cursorColor: ink,
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        isCollapsed: true,
        border: InputBorder.none,
        prefixIcon: bare == null ? SizedBox(height: height) : null,
        prefixIconConstraints: const BoxConstraints(),
        hintText: widget.hint,
        hintStyle: style.copyWith(
          color: widget.onGlass ? colors.glassInk2 : colors.label2,
        ),
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => _finish(null),
      },
      child: Semantics(
        label: widget.hint,
        child: bare != null
            ? field
            : Container(
                height: height,
                padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s1),
                decoration: BoxDecoration(
                  color: widget.onGlass ? colors.glassPress : colors.fill2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: widget.onGlass ? colors.glassInk2 : colors.label2,
                    width: 1.5,
                  ),
                ),
                child: field,
              ),
      ),
    );
  }
}

/// 名字欄位右邊反白的打勾。
class ConfirmNameButton extends StatelessWidget {
  const ConfirmNameButton({
    super.key,
    required this.label,
    required this.size,
    required this.onTap,
  });

  final String label;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ShellButton(
    onTap: onTap,
    tooltip: label,
    label: label,
    focusRadius: 999,
    pressScale: FmpMotion.iconPressScale,
    builder: (context, _) => Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.fmpColors.accentFill,
        shape: BoxShape.circle,
      ),
      child: FmpIcon(
        FmpIcons.check,
        size: 16,
        color: context.fmpColors.accentInk,
      ),
    ),
  );
}
