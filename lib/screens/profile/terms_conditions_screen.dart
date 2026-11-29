import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../constants/app_colors.dart';
import '../../widgets/tactile_wrapper.dart';

class TermsConditionsScreen extends StatefulWidget {
  const TermsConditionsScreen({super.key});

  @override
  State<TermsConditionsScreen> createState() => _TermsConditionsScreenState();
}

class _TermsConditionsScreenState extends State<TermsConditionsScreen> {
  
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
                          "Terms & Conditions",
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Effective Date: November 17, 2026",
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

                // Sections
                ..._termsSections.map(
                  (section) => Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.card,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            section.title,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...section.paragraphs.map(
                            (paragraph) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                paragraph,
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: 13,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ),
                          ...section.bullets.map(
                            (bullet) => Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: 6,
                                      right: 10,
                                    ),
                                    child: Container(
                                      width: 5,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: colors.hero,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: RichText(
                                      text: TextSpan(
                                        style: TextStyle(
                                          color: colors.textSecondary,
                                          fontSize: 13,
                                          height: 1.5,
                                        ),
                                        children: [
                                          if (bullet.label != null)
                                            TextSpan(
                                              text: '${bullet.label} ',
                                              style: TextStyle(
                                                color: colors.textPrimary,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          TextSpan(text: bullet.text),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TermsSection {
  final String title;
  final List<String> paragraphs;
  final List<_TermsBullet> bullets;

  const _TermsSection({
    required this.title,
    this.paragraphs = const [],
    this.bullets = const [],
  });
}

class _TermsBullet {
  final String? label;
  final String text;

  const _TermsBullet({this.label, required this.text});
}

const List<_TermsSection> _termsSections = [
  _TermsSection(
    title: '1. Acceptance of Terms',
    paragraphs: [
      'By downloading, accessing, or using Expilio, you agree to be bound by these Terms & Conditions. If you do not agree, please discontinue use of the application.',
    ],
  ),
  _TermsSection(
    title: '2. Description of Service',
    paragraphs: [
      'Expilio is a personal finance, receipt archiving, and shared-expense tracking application. Expilio provides organizational and analytical tools only and does not provide financial, accounting, tax, or legal advice. You are responsible for verifying all figures, exchange rates, and AI-extracted receipt details.',
    ],
  ),
  _TermsSection(
    title: '3. User Accounts & Shared Ledgers',
    bullets: [
      _TermsBullet(
        text:
            'You are responsible for maintaining the security of your device and login credentials.',
      ),
      _TermsBullet(
        text:
            'When using shared expenses or groups, only connect with individuals you trust. Entries logged in a shared ledger are visible to the participating contact or group members.',
      ),
    ],
  ),
  _TermsSection(
    title: '4. Subscriptions, Billing & Quotas',
    paragraphs: [
      'Expilio offers a Free tier alongside auto-renewing Personal and Pro subscription plans (billed monthly or annually):',
    ],
    bullets: [
      _TermsBullet(
        label: 'Billing & Renewal:',
        text:
            'Payment is charged to your Apple ID or Google Play account upon confirmation of purchase. Subscriptions automatically renew unless canceled at least 24 hours before the end of the current billing period.',
      ),
      _TermsBullet(
        label: 'Managing & Canceling:',
        text:
            'Manage, upgrade, downgrade, or cancel your subscription anytime in your Apple App Store or Google Play Store account settings. Deleting the app does not cancel an active subscription.',
      ),
      _TermsBullet(
        label: 'AI Credits:',
        text:
            'Monthly allocations are 200 credits (Free), 10,000 credits (Personal), and 50,000 credits (Pro). Unused AI credits reset monthly and do not roll over.',
      ),
      _TermsBullet(
        label: 'Cloud Storage & 30-Day Downgrade Policy:',
        text:
            'Storage quotas are 100 MB (Free), 50 GB (Personal), and 200 GB (Pro). If you downgrade or expire over your new limit: (1) existing files remain viewable and offline tracking continues; (2) new cloud backups pause immediately; and (3) you have a 30-day grace period to free up space or re-subscribe before the oldest cloud attachments may be automatically and permanently deleted.',
      ),
    ],
  ),
  _TermsSection(
    title: '5. Acceptable Use',
    paragraphs: ['You agree not to:'],
    bullets: [
      _TermsBullet(
        text:
            'Upload unlawful, malicious, or infringing files to cloud storage.',
      ),
      _TermsBullet(
        text:
            'Attempt to reverse-engineer, bypass quota enforcement, or disrupt our servers and APIs.',
      ),
      _TermsBullet(
        text:
            'Abuse automated or AI features in a manner that degrades service stability.',
      ),
    ],
  ),
  _TermsSection(
    title: '6. Backups & Limitation of Liability',
    paragraphs: [
      'While we take reasonable precautions to protect synced data, you are encouraged to periodically export your records via CSV. To the maximum extent permitted by law, Expilio is provided "as is" without warranties of any kind, and we shall not be liable for indirect, incidental, or consequential damages resulting from your use of the app.',
    ],
  ),
  _TermsSection(
    title: '7. Termination & Governing Law',
    paragraphs: [
      'We may suspend or terminate accounts that violate these Terms. You may delete your account at any time.',
      'These Terms are governed by the laws of India, without regard to conflict-of-law principles. For inquiries, contact support@expilio.app.',
    ],
  ),
];