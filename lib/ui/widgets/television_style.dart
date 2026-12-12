import 'package:flutter/material.dart';

const tvBackground = Color(0xFF101015);
const tvAccent = Color(0xFF8C7BFF);
const tvFocusInk = Color(0xFF121216);
const tvScoreColor = Color(0xFFF5C451);
const tvTextPrimary = Color(0xFFF2F2F5);
const tvTextSecondary = Color(0xFFC9C9D3);
const tvTextMuted = Color(0xFF9A9AAA);
const tvTextFaint = Color(0xFF85859A);
const tvFocusDuration = Duration(milliseconds: 150);
const tvFocusShadow = <BoxShadow>[
  BoxShadow(color: Color(0x80000000), blurRadius: 22, offset: Offset(0, 8)),
];

TextStyle tvText(
  double size,
  double line,
  Color color, [
  FontWeight weight = FontWeight.w400,
]) => TextStyle(
  fontSize: size,
  height: line / size,
  color: color,
  fontWeight: weight,
);

class TelevisionSurface extends StatelessWidget {
  const TelevisionSurface({
    super.key,
    required this.focused,
    required this.color,
    required this.radius,
    required this.height,
    required this.onTap,
    required this.child,
    this.scale = 1.06,
    this.padding = 0,
  });
  final bool focused;
  final double scale;
  final Color color;
  final double radius;
  final double height;
  final double padding;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: AnimatedScale(
      scale: focused ? scale : 1,
      duration: tvFocusDuration,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: focused ? Colors.white : color,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: focused ? tvFocusShadow : null,
        ),
        child: SizedBox(
          height: height,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: padding),
            child: Center(widthFactor: 1, child: child),
          ),
        ),
      ),
    ),
  );
}
