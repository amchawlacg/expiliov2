import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../constants/app_colors.dart';
import '../../widgets/tactile_wrapper.dart';

class PrivacyPolicyScreen extends StatefulWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  State<PrivacyPolicyScreen> createState() => _PrivacyPolicyScreenState();
}

class _PrivacyPolicyScreenState extends State<PrivacyPolicyScreen> {
  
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
                          "Privacy Policy",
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
                ..._sections.map(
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

class _PolicySection {
  final String title;
  final List<String> paragraphs;
  final List<_PolicyBullet> bullets;

  const _PolicySection({
    required this.title,
    this.paragraphs = const [],
    this.bullets = const [],
  });
}

class _PolicyBullet {
  final String? label;
  final String text;

  const _PolicyBullet({this.label, required this.text});
}

const List<_PolicySection> _sections = [
  _PolicySection(
    title: '1. Overview',
    paragraphs: [
      'Expilio ("we," "our," or "us") is built with an offline-first, privacy-focused architecture. Your personal financial records are stored locally on your device by default, and cloud services are used only to enable multi-device synchronization, shared expense ledgers, receipt backups, and optional AI features when you sign in.',
    ],
  ),
  _PolicySection(
    title: '2. Information We Collect & Process',
    paragraphs: [
      'Depending on how you use Expilio, we process the following categories of information:',
    ],
    bullets: [
      _PolicyBullet(
        label: 'Account & Profile:',
        text:
            'When you sign in (via Firebase Authentication / Google / Apple Sign-In), we store your user ID, display name, email address, and selected avatar ID.',
      ),
      _PolicyBullet(
        label: 'Financial & Ledger Data:',
        text:
            'Expense and income entries, amounts, currencies, exchange rates, categories, notes, payment methods, dates, and shared split-expense records you enter.',
      ),
      _PolicyBullet(
        label: 'Receipts & Cloud Attachments:',
        text:
            'Images and PDF invoices attached to transactions. When cloud backup is active, files are uploaded to encrypted cloud object storage (Cloudflare R2).',
      ),
      _PolicyBullet(
        label: 'Contacts & Shared Groups:',
        text:
            'When you connect with other users via a 6-digit share code or join a shared expense group, we store your contact pairing and group membership to sync shared balances.',
      ),
      _PolicyBullet(
        label: 'AI Processing Inputs:',
        text:
            'When you use AI receipt scanning or the conversational spending assistant, relevant receipt text/image or prompt context is sent securely to Google Gemini API solely to extract fields or answer your query. Your financial data is not used to train public AI models.',
      ),
      _PolicyBullet(
        label: 'Subscriptions & Device Tokens:',
        text:
            'Purchase status, product tier (Free, Personal, Pro), and renewal metadata managed via RevenueCat, Apple App Store, and Google Play, plus Firebase Cloud Messaging (FCM) tokens for background sync updates.',
      ),
    ],
  ),
  _PolicySection(
    title: '3. How We Use Your Information',
    paragraphs: ['We use your data strictly to:'],
    bullets: [
      _PolicyBullet(
        text: 'Store, organize, and calculate your personal and shared expenses.',
      ),
      _PolicyBullet(
        text:
            'Synchronize your ledger, contacts, and attachments across your signed-in devices.',
      ),
      _PolicyBullet(
        text:
            'Process receipt scans and answer your spending queries via AI features.',
      ),
      _PolicyBullet(
        text:
            'Enforce monthly AI credit allowances and cloud storage quotas for your subscription tier.',
      ),
      _PolicyBullet(
        text:
            'Maintain app security, prevent fraud, and diagnose technical errors.',
      ),
    ],
  ),
  _PolicySection(
    title: '4. Third-Party Infrastructure',
    paragraphs: [
      'We do not sell, rent, or trade your personal or financial data to third parties or advertisers. We rely on:',
    ],
    bullets: [
      _PolicyBullet(
        label: 'Google Firebase:',
        text: 'Authentication and background sync push notifications.',
      ),
      _PolicyBullet(
        label: 'Cloudflare R2:',
        text: 'Encrypted cloud storage for receipt images and PDF attachments.',
      ),
      _PolicyBullet(
        label: 'RevenueCat, Apple & Google Play:',
        text: 'In-app subscription billing and entitlement verification.',
      ),
      _PolicyBullet(
        label: 'Google Gemini API:',
        text: 'On-demand AI receipt parsing and spending assistant responses.',
      ),
    ],
  ),
  _PolicySection(
    title: '5. Data Retention & Account Deletion',
    bullets: [
      _PolicyBullet(
        label: 'Local Data:',
        text:
            'Remains on your device until you clear app data or uninstall Expilio.',
      ),
      _PolicyBullet(
        label: 'Cloud Data & Downgrades:',
        text:
            'If you downgrade or cancel a paid plan and exceed your new tier\'s storage limit, new cloud backups pause immediately, and excess cloud attachments older than 30 days may be automatically purged.',
      ),
      _PolicyBullet(
        label: 'Account Deletion:',
        text:
            'You may permanently delete your account and all cloud records at any time from Security & Data in your profile settings or by contacting support@expilio.app.',
      ),
    ],
  ),
  _PolicySection(
    title: '6. Security & Children\'s Privacy',
    paragraphs: [
      'All data transmitted between Expilio and our servers is encrypted in transit using HTTPS/TLS, and cloud attachments are accessed via short-lived presigned URLs.',
      'Expilio is not intended for children under the age of 13 (or the applicable age of digital consent in your jurisdiction).',
    ],
  ),
  _PolicySection(
    title: '7. Changes & Contact',
    paragraphs: [
      'We may update this Privacy Policy periodically by updating the Effective Date above. For privacy questions or data requests, contact support@expilio.app.',
    ],
  ),
];