import 'package:flutter/material.dart';

@immutable
class AppColorScheme extends ThemeExtension<AppColorScheme> {
  // Backgrounds & Surfaces
  final Color background;
  final Color card;
  final Color cardLight;

  // Red & Green Colors
  final Color red;
  final Color redLight;
  final Color green;
  final Color greenLight;

  // Accents & Brand
  final Color primary;
  final Color hero;
  final Color heroLight;
  final Color heroShadow;
  final Color heroBackground;

  final Color secondary;
  final Color secondaryLight;

  // Text
  final Color textPrimary;
  final Color textSecondary;
  final Color textHint;
  final Color textClock;

  // Borders & Dividers
  final Color border;
  final Color divider;
  final Color borderHover;

  // Icons
  final Color iconCircle;
  final Color iconBackground;

  // Chips
  final Color chipBackground;
  final Color chipBorder;

  // Transaction Types
  final Color income;
  final Color expense;
  final Color transfer;
  final Color incomeBackground;
  final Color expenseBackground;
  final Color transferBackground;

  // Chat Bubbles
  final Color chatBubbleUser;
  final Color chatBubbleUserText;
  final Color chatBubbleBotText;

  // Shadows
  final Color shadow;
  final Color idle;
  final Color hover;

  const AppColorScheme({
    required this.background,
    required this.card,
    required this.cardLight,
    required this.red,
    required this.green,
    required this.redLight,
    required this.greenLight,
    required this.primary,
    required this.hero,
    required this.heroLight,
    required this.heroShadow,
    required this.heroBackground,
    required this.secondary,
    required this.secondaryLight,
    required this.textPrimary,
    required this.textSecondary,
    required this.textHint,
    required this.textClock,
    required this.border,
    required this.divider,
    required this.borderHover,
    required this.iconCircle,
    required this.iconBackground,
    required this.chipBackground,
    required this.chipBorder,
    required this.income,
    required this.expense,
    required this.transfer,
    required this.incomeBackground,
    required this.expenseBackground,
    required this.transferBackground,
    required this.chatBubbleUser,
    required this.chatBubbleUserText,
    required this.chatBubbleBotText,
    required this.shadow,
    required this.idle,
    required this.hover,
  });

  // ===========================================================================
  // 🌙 DARK THEME PALETTE
  // ===========================================================================
  static const dark = AppColorScheme(
    background: Color(0xff0f0f0f),
    card: Color(0xff0f0f0f),
    cardLight: Color(0xff2a2a2a),
    red: Color.fromARGB(255, 250, 69, 90),
    redLight: Color.fromARGB(255, 67, 34, 34),
    green: Color(0xff2B8A3E),
    greenLight: Color(0xffADEAB9),
    primary: Color(0xff7BC000),
    hero: Color.fromARGB(255, 0, 111, 208),
    heroLight: Color.fromARGB(255, 0, 126, 222),///heroLight: Color.fromARGB(255, 92, 184, 255),
    heroShadow: Colors.orange,//Color.fromARGB(255, 216, 194, 255),
    heroBackground: Color.fromARGB(255, 41, 44, 110),
    secondaryLight: Color.fromARGB(255, 59, 59, 59),
    secondary: Color(0xff2a2a2a),
    textPrimary: Color(0xffE3E3E3),
    textSecondary: Color(0xffA8A8A8),
    textHint: Color(0xff7D7D7D),
    textClock: Color.fromARGB(255, 233, 233, 233),
    border: Color(0xff413A39),
    divider: Color(0xff3B3534),
    borderHover: Color(0xff57504F),
    iconCircle: Color(0xff2D2538),
    iconBackground: Color(0xff363130),
    chipBackground: Color(0xff35302F),
    chipBorder: Color(0xff47403F),
    income: Color(0xff69F0AE),
    expense: Color(0xffFF5252),
    transfer: Color(0xff64B5F6),
    incomeBackground: Color(0xff173827),
    expenseBackground: Color(0xff401F22),
    transferBackground: Color(0xff1C3448),
    chatBubbleUser: Color(0xff171717), // Subtle dark green container matching brand
    chatBubbleUserText: Color(0xffE3E3E3),
    chatBubbleBotText: Color(0xffE3E3E3),
    shadow: Color(0x33000000),
    idle: Color.fromARGB(255, 170, 173, 176),
    hover: Color.fromARGB(255, 129, 130, 131),
  );

  // ===========================================================================
  // ☀️ LIGHT THEME PALETTE
  // ===========================================================================
  static const light = AppColorScheme(
    background: Color(0xffFFFFFF),
    card: Color(0xffFFFFFF),
    cardLight: Color.fromARGB(255, 242, 242, 247),
    red: Color.fromARGB(255, 255, 81, 81),
    redLight: Color(0xffffdfdf),
    green: Color(0xff2B8A3E),
    greenLight: Color(0xffADEAB9),
    primary: Color(0xff5C940D),
    hero: Color(0xFF0088FF),
    heroLight: Color(0xFF007EDE),//heroLight: Color.fromARGB(255, 92, 184, 255),
    heroShadow: Colors.orange,//Color(0xFFD3E2EE),
    heroBackground:  Color.fromARGB(255, 203, 232, 255),
    secondary: Color.fromARGB(255, 182, 187, 191),
    secondaryLight: Color.fromARGB(255, 242, 242, 247), //same as card
    textPrimary: Color(0xff212529),
    textSecondary: Color(0xff6C757D),
    textHint: Color(0xffADB5BD),
    textClock: Colors.white,
    border: Color(0xffDEE2E6),
    divider: Color(0xffE9ECEF),
    borderHover: Color(0xffCED4DA),
    iconCircle: Color(0xffEDE9FE),
    iconBackground: Color(0xffF1F3F5),
    chipBackground: Color(0xffE9ECEF),
    chipBorder: Color(0xffCED4DA),
    income: Color(0xff2B8A3E),
    expense: Color(0xffE03131),
    transfer: Color(0xff1971C2),
    incomeBackground: Color(0xffD3F9D8),
    expenseBackground: Color(0xffFFE3E3),
    transferBackground: Color(0xffD0EBFF),
    chatBubbleUser: Color(0xFF0088FF),
    chatBubbleUserText: Color.fromARGB(255, 251, 252, 251),
    chatBubbleBotText: Color(0xff212529),
    shadow: Color(0x1A000000),
    idle: Color.fromARGB(255, 170, 173, 176),
    hover: Color.fromARGB(255, 129, 130, 131),
  );

  @override
  AppColorScheme copyWith({
    Color? background,
    Color? card,
    Color? cardLight,
    Color? red,
    Color? redLight,
    Color? green,
    Color? greenLight,
    Color? primary,
    Color? hero,
    Color? heroLight,
    Color? heroShadow,
    Color? secondary,
    Color? secondaryLight,
    Color? textPrimary,
    Color? textSecondary,
    Color? textHint,
    Color? textClock,
    Color? border,
    Color? divider,
    Color? borderHover,
    Color? iconCircle,
    Color? iconBackground,
    Color? chipBackground,
    Color? chipBorder,
    Color? income,
    Color? expense,
    Color? transfer,
    Color? incomeBackground,
    Color? expenseBackground,
    Color? transferBackground,
    Color? chatBubbleUser,
    Color? chatBubbleUserText,
    Color? chatBubbleBotText,
    Color? shadow,
    Color? idle,
    Color? hover,
  }) {
    return AppColorScheme(
      background: background ?? this.background,
      card: card ?? this.card,
      cardLight: cardLight ?? this.cardLight,
      red: red ?? this.red,
      redLight: redLight ?? this.redLight,
      green: green ?? this.green,
      greenLight: greenLight ?? this.greenLight,
      primary: primary ?? this.primary,
      hero: hero ?? this.hero,
      heroLight: heroLight ?? this.heroLight,
      heroShadow: heroShadow ?? this.heroShadow,
      heroBackground: heroBackground ?? this.heroBackground,
      secondary: secondary ?? this.secondary,
      secondaryLight: secondaryLight ?? this.secondaryLight,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textHint: textHint ?? this.textHint,
      textClock: textClock ?? this.textClock,
      border: border ?? this.border,
      divider: divider ?? this.divider,
      borderHover: borderHover ?? this.borderHover,
      iconCircle: iconCircle ?? this.iconCircle,
      iconBackground: iconBackground ?? this.iconBackground,
      chipBackground: chipBackground ?? this.chipBackground,
      chipBorder: chipBorder ?? this.chipBorder,
      income: income ?? this.income,
      expense: expense ?? this.expense,
      transfer: transfer ?? this.transfer,
      incomeBackground: incomeBackground ?? this.incomeBackground,
      expenseBackground: expenseBackground ?? this.expenseBackground,
      transferBackground: transferBackground ?? this.transferBackground,
      chatBubbleUser: chatBubbleUser ?? this.chatBubbleUser,
      chatBubbleUserText: chatBubbleUserText ?? this.chatBubbleUserText,
      chatBubbleBotText: chatBubbleBotText ?? this.chatBubbleBotText,
      shadow: shadow ?? this.shadow,
      idle: idle ?? this.idle,
      hover: hover ?? this.hover,
    );
  }

  @override
  AppColorScheme lerp(ThemeExtension<AppColorScheme>? other, double t) {
    if (other is! AppColorScheme) return this;
    return AppColorScheme(
      background: Color.lerp(background, other.background, t)!,
      card: Color.lerp(card, other.card, t)!,
      cardLight: Color.lerp(cardLight, other.cardLight, t)!,
      red: Color.lerp(red, other.red, t)!,
      redLight: Color.lerp(redLight, other.redLight, t)!,
      green: Color.lerp(green, other.green, t)!,
      greenLight: Color.lerp(greenLight, other.greenLight, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      hero: Color.lerp(hero, other.hero, t)!,
      heroLight: Color.lerp(heroLight, other.heroLight, t)!,
      heroShadow: Color.lerp(heroShadow, other.heroShadow, t)!,
      heroBackground: Color.lerp(heroBackground, other.heroBackground, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      secondaryLight: Color.lerp(secondaryLight, other.secondaryLight, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textHint: Color.lerp(textHint, other.textHint, t)!,
      textClock: Color.lerp(textClock, other.textClock, t)!,
      border: Color.lerp(border, other.border, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      borderHover: Color.lerp(borderHover, other.borderHover, t)!,
      iconCircle: Color.lerp(iconCircle, other.iconCircle, t)!,
      iconBackground: Color.lerp(iconBackground, other.iconBackground, t)!,
      chipBackground: Color.lerp(chipBackground, other.chipBackground, t)!,
      chipBorder: Color.lerp(chipBorder, other.chipBorder, t)!,
      income: Color.lerp(income, other.income, t)!,
      expense: Color.lerp(expense, other.expense, t)!,
      transfer: Color.lerp(transfer, other.transfer, t)!,
      incomeBackground: Color.lerp(incomeBackground, other.incomeBackground, t)!,
      expenseBackground: Color.lerp(expenseBackground, other.expenseBackground, t)!,
      transferBackground: Color.lerp(transferBackground, other.transferBackground, t)!,
      chatBubbleUser: Color.lerp(chatBubbleUser, other.chatBubbleUser, t)!,
      chatBubbleUserText: Color.lerp(chatBubbleUserText, other.chatBubbleUserText, t)!,
      chatBubbleBotText: Color.lerp(chatBubbleBotText, other.chatBubbleBotText, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      idle: Color.lerp(idle, other.idle, t)!,
      hover: Color.lerp(hover, other.hover, t)!,
    );
  }
}

class AppColors {
  // Category Colors
  static const food = Color(0xffF2994A);
  static const shopping = Color(0xff4A90E2);
  static const travel = Color(0xff56CCF2);
  static const entertainment = Color(0xffBB6BD9);
  static const business = Color(0xff9B51E0);
  static const salary = Color(0xff27AE60);
  static const fuel = Color(0xffF2C94C);
  static const health = Color(0xffEB5757);
  static const groceries = Color(0xff26A69A);
  static const education = Color(0xff5C6BC0);
  static const bills = Color(0xffFF7043);
  static const loan = Color(0xffFF8F00);        // 👈 Added for Loan (Amber/Orange)
  static const transfer = Color(0xff0097A7);    // 👈 Added for Transfer (Dark Cyan)
  static const other = Color(0xff78909C);       // 👈 Added for Other (Slate Grey)
  static const investments = Color(0xff26C6DA);
  static const gifts = Color(0xffEC407A);
  static const transport = Color(0xff42A5F5);
  static const rent = Color(0xff8D6E63);
  static const defaultCategory = Color(0xff5C5C5C);

  // Status Colors
  static const synced = Color(0xff4CAF50);
  static const pending = Color(0xffFFB300);
  static const deleted = Color(0xffEF5350);

  // Ordered chart palette (index-based: N items use the first N colors)
    static const List<Color> chartPalette = [
    Color(0xFF3B82F6), // 0 - Blue
    Color(0xFFF97316), // 1 - Orange
    Color(0xFF10B981), // 2 - Green (Emerald)
    Color(0xFF8B5CF6), // 3 - Purple
    Color(0xFFEF4444), // 4 - Red
    Color(0xFF14B8A6), // 5 - Teal
    Color(0xFFF59E0B), // 6 - Amber / Yellow
    Color(0xFFEC4899), // 7 - Pink
    Color(0xFF4F46E5), // 8 - Indigo
    Color(0xFF8D6E63), // 9 - Brown
    Color(0xFFFF7043), // 10 - Coral
    Color(0xFF06B6D4), // 11 - Cyan / Sky Blue
    Color(0xFF64748B), // 12 - Slate
  ];


  static Color chartColorAt(int index) =>
      chartPalette[index % chartPalette.length];
}

class AppChartDefaults {
  const AppChartDefaults._();

  // Entry animation (Pie, Bar, Line)
  static const Duration entryDuration = Duration(milliseconds: 1200);
  static const Curve entryCurve = Curves.easeOutCubic;

  // Hover animation (Pie & Bar once entry finishes; Line stays Duration.zero)
  static const Duration hoverDuration = Duration(milliseconds: 180);
  static const Curve hoverCurve = Curves.easeOutCubic;

  // Hover emphasis (opacity for non-hovered items)
  static const double inactiveOpacity = 0.6;
}

extension AppThemeContext on BuildContext {
  AppColorScheme get colors =>
      Theme.of(this).extension<AppColorScheme>() ?? AppColorScheme.dark;
}
