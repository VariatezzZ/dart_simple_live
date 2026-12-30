import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

class AppColors {
  static ColorScheme lightColorScheme = ColorScheme.fromSwatch(
    primarySwatch: Colors.pink,
    brightness: Brightness.dark,
    //primaryColorDark: const Color(0xfff06595),
    accentColor: const Color(0xfff06595),
  );
}

class AppStyle {
  static ThemeData lightTheme = ThemeData(
    colorScheme: AppColors.lightColorScheme,
    appBarTheme: const AppBarTheme(
      elevation: 0,
      centerTitle: true,
    ),
    scaffoldBackgroundColor: const Color(0xfffafafa),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.all(AppColors.lightColorScheme.primary),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.all(AppColors.lightColorScheme.primary),
    ),
    fontFamily: Platform.isWindows ? 'Microsoft YaHei' : null,
  );

  static SizedBox get vGap8 => SizedBox(
        height: 8.w,
      );
  static SizedBox get vGap12 => SizedBox(
        height: 12.w,
      );
  static SizedBox get vGap16 => SizedBox(
        height: 16.w,
      );
  static SizedBox get vGap24 => SizedBox(
        height: 24.w,
      );
  static SizedBox get vGap32 => SizedBox(
        height: 32.w,
      );
  static SizedBox get vGap48 => SizedBox(
        height: 48.w,
      );
  static SizedBox get hGap12 => SizedBox(
        width: 12.w,
      );
  static SizedBox get hGap16 => SizedBox(
        width: 16.w,
      );
  static SizedBox get hGap20 => SizedBox(
        width: 20.w,
      );
  static SizedBox get hGap24 => SizedBox(
        width: 24.w,
      );
  static SizedBox get hGap32 => SizedBox(
        width: 32.w,
      );
  static SizedBox get hGap40 => SizedBox(
        width: 40.w,
      );
  static SizedBox get hGap48 => SizedBox(
        width: 48.w,
      );

  static EdgeInsets get edgeInsetsH8 => EdgeInsets.symmetric(horizontal: 8.w);
  static EdgeInsets get edgeInsetsH16 => EdgeInsets.symmetric(horizontal: 16.w);
  static EdgeInsets get edgeInsetsH20 => EdgeInsets.symmetric(horizontal: 20.w);
  static EdgeInsets get edgeInsetsH24 => EdgeInsets.symmetric(horizontal: 24.w);
  static EdgeInsets get edgeInsetsH48 => EdgeInsets.symmetric(horizontal: 48.w);

  static EdgeInsets get edgeInsetsV8 => EdgeInsets.symmetric(vertical: 8.w);
  static EdgeInsets get edgeInsetsV12 => EdgeInsets.symmetric(vertical: 12.w);
  static EdgeInsets get edgeInsetsV32 => EdgeInsets.symmetric(vertical: 32.w);

  static EdgeInsets get edgeInsetsA12 => EdgeInsets.all(12.w);
  static EdgeInsets get edgeInsetsA16 => EdgeInsets.all(16.w);
  static EdgeInsets get edgeInsetsA20 => EdgeInsets.all(20.w);
  static EdgeInsets get edgeInsetsA24 => EdgeInsets.all(24.w);
  static EdgeInsets get edgeInsetsA32 => EdgeInsets.all(32.w);
  static EdgeInsets get edgeInsetsA40 => EdgeInsets.all(40.w);
  static EdgeInsets get edgeInsetsA48 => EdgeInsets.all(48.w);

  static EdgeInsets get edgeInsetsR8 => EdgeInsets.only(right: 8.w);
  static EdgeInsets get edgeInsetsR12 => EdgeInsets.only(right: 12.w);

  static BorderRadius get radius8 => BorderRadius.circular(8.w);
  static BorderRadius get radius12 => BorderRadius.circular(12.w);
  static BorderRadius get radius16 => BorderRadius.circular(16.w);
  static BorderRadius get radius32 => BorderRadius.circular(32.w);

  static const colorBlack33 = Color(0xff333333);

  static TextStyle get titleStyleWhite => TextStyle(
        color: Colors.white,
        fontSize: 40.w,
      );
  static TextStyle get textStyleWhite => TextStyle(
        color: Colors.white,
        fontSize: 32.w,
      );
  static TextStyle get textStyleBlack => TextStyle(
        color: colorBlack33,
        fontSize: 32.w,
      );
  static TextStyle get subTextStyleWhite => TextStyle(
        color: Colors.white54,
        fontSize: 24.w,
        height: 1.0,
      );
  static TextStyle get subTextStyleBlack => TextStyle(
        color: Colors.black54,
        fontSize: 24.w,
        height: 1.0,
      );

  static List<BoxShadow> get highlightShadow => [
        BoxShadow(
          blurRadius: 6.w,
          spreadRadius: 2.w,
          color: Colors.pink.shade400,
          //color: Color.fromARGB(255, 255, 120, 167),
        )
      ];
}
