import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../constants/app_colors.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/tactile_wrapper.dart';

class HelpFeedbackScreen extends StatefulWidget {
  final String accountId;
  final String planTier;

  const HelpFeedbackScreen({
    super.key,
    required this.accountId,
    required this.planTier,
  });

  @override
  State<HelpFeedbackScreen> createState() => _HelpFeedbackScreenState();
}

class _HelpFeedbackScreenState extends State<HelpFeedbackScreen> {
  int? _expandedFaqIndex;

  static const String _supportEmail = "support@expilio.app";
  static const String _appVersion = "v1.0.4 (24)";

  void _copyToClipboard(String text, String toastMessage) {
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.selectionClick();
    context.showSnackBar(toastMessage, type: SnackBarType.success);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.only(top: 15, bottom: 28),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top Header matching ProfileScreen
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Help & Feedback",
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Support, diagnostics & common questions",
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    TactileWrapper(
  onTap: () => Navigator.pop(context),
  builder: (context, isActive) => AnimatedContainer(
    duration: const Duration(milliseconds: 150),
    padding: const EdgeInsets.all(8),
    decoration: BoxDecoration(
      color: isActive
          ? colors.cardLight
          : colors.cardLight.withValues(alpha: 0),
      borderRadius: BorderRadius.circular(999),
    ),
    child: SvgPicture.asset(
      'assets/icons/components/close.svg',
      width: 20,
      height: 20,
      colorFilter: ColorFilter.mode(
        colors.textPrimary,
        BlendMode.srcIn,
      ),
    ),
  ),
),
                  ],
                ),
                const SizedBox(height: 20),

                // Section 1: Contact & Diagnostics
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    "Contact & Diagnostics",
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: colors.card,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: [
                      _buildActionTile(
                        icon: Icons.mail_outline_rounded,
                        iconColor: colors.hero,
                        title: "Email Support",
                        subtitle: _supportEmail,
                        onTap: () => _copyToClipboard(
                          _supportEmail,
                          "Copied $_supportEmail to clipboard",
                        ),
                      ),
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: colors.cardLight.withValues(alpha: 0.6),
                        indent: 16,
                        endIndent: 16,
                      ),
                      _buildActionTile(
                        icon: Icons.badge_outlined,
                        iconColor: colors.textPrimary,
                        title: "Copy Support Diagnostics",
                        subtitle:
                            "${widget.accountId} • ${widget.planTier} • $_appVersion",
                        onTap: () => _copyToClipboard(
                          "Account ID: ${widget.accountId} | Plan: ${widget.planTier} | Version: $_appVersion",
                          "Support diagnostics copied to clipboard",
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Section 2: Quick Answers (FAQ)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    "Frequently Asked Questions",
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: colors.card,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: List.generate(_faqs.length, (index) {
                      final faq = _faqs[index];
                      final isExpanded = _expandedFaqIndex == index;

                      return Column(
                        children: [
                          if (index > 0)
                            Divider(
                              height: 1,
                              thickness: 1,
                              color: colors.cardLight.withValues(alpha: 0.6),
                              indent: 16,
                              endIndent: 16,
                            ),
                          TactileWrapper(
  enableHaptics: true,
  onTap: () {
    setState(() {
      _expandedFaqIndex = isExpanded ? null : index;
    });
  },
  builder: (context, isActive) => AnimatedContainer(
    duration: const Duration(milliseconds: 150),
    padding: const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 14,
    ),
    decoration: BoxDecoration(
      color: isActive
          ? colors.cardLight.withValues(alpha: 0.5)
          : colors.cardLight.withValues(alpha: 0.0),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                faq.question,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 8),
            AnimatedRotation(
              turns: isExpanded ? 0.5 : 0.0,
              duration: const Duration(
                milliseconds: 200,
              ),
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: colors.textSecondary,
              ),
            ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          child: isExpanded
              ? Padding(
                  padding: const EdgeInsets.only(
                    top: 8,
                  ),
                  child: Text(
                    faq.answer,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 13,
                      height: 1.45,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    ),
  ),
),
                        ],
                      );
                    }),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActionTile({
  required IconData icon,
  required Color iconColor,
  required String title,
  required String subtitle,
  required VoidCallback onTap,
}) {
  final colors = context.colors;
  return TactileWrapper(
    onTap: onTap,
    builder: (context, isActive) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: isActive
            ? colors.cardLight.withValues(alpha: 0.5)
            : colors.cardLight.withValues(alpha: 0.0),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: iconColor),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.copy_rounded,
            size: 16,
            color: colors.textSecondary,
          ),
        ],
      ),
    ),
  );
}
}

class _FaqItem {
  final String question;
  final String answer;

  const _FaqItem({required this.question, required this.answer});
}

const List<_FaqItem> _faqs = [
  _FaqItem(
    question: "How does offline-first sync work?",
    answer:
        "All expenses and edits save instantly to your device's local database so Expilio works with zero internet. When signed in and online, changes sync automatically across your devices.",
  ),
  _FaqItem(
    question: "How do I restore my subscription on a new device?",
    answer:
        "Sign in with the same account, go to Profile → Subscription & Plan, and tap Restore Purchases. Ensure your device is signed into the Apple ID or Google Play account used for the purchase.",
  ),
  _FaqItem(
    question: "What happens if I downgrade and exceed my storage limit?",
    answer:
        "Your existing files remain viewable and offline tracking continues normally. New cloud backups pause immediately, and you have a 30-day grace period to free up space or re-subscribe before the oldest cloud attachments are removed.",
  ),
  _FaqItem(
    question: "Do unused monthly AI credits roll over?",
    answer:
        "No. AI credits reset at the start of each monthly cycle (200 for Free, 10,000 for Personal, and 50,000 for Pro).",
  ),
  _FaqItem(
    question: "How do I export or permanently delete my data?",
    answer:
        "Go to Profile → Security & Data. You can export all transactions as a CSV spreadsheet anytime, or tap Delete Account & Data to permanently wipe your cloud and local records.",
  ),
];