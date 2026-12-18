// GENERATED from docs/privacy.html. Edit docs/privacy.html, then regenerate.
// Text is rendered by lib/legal/privacy_policy_screen.dart. **bold** marks emphasis.

class PolicyBlock {
  const PolicyBlock.p(this.text) : items = const [];
  const PolicyBlock.ul(this.items) : text = '';
  final String text;
  final List<String> items;
  bool get isList => items.isNotEmpty;
}

class PolicySection {
  const PolicySection(this.title, this.blocks);
  final String title;
  final List<PolicyBlock> blocks;
}

const kPolicyEffective = "15 December 2026";
const kPolicyUrl = 'https://volt-legals.volt-circuits.workers.dev/privacy';
const kDeleteAccountUrl = 'https://volt-legals.volt-circuits.workers.dev/delete-account';
const kPrivacyEmail = 'volt.circuits@gmail.com';

const kPolicyIntro = <String>[
  "Effective date: 15 December 2026 · Last updated: 17 December 2026",
  "Volt (\"Volt\", \"we\", \"us\", \"our\") is a mobile app that teaches electronics through short lessons, a circuit simulator called VoltSim, an AI assistant and a learner community. This policy explains what personal information we collect, why we collect it, who we share it with, and the choices you have. By creating an account or using Volt you agree to this policy.",
  "Volt is operated by an individual developer based in Nsukka, Enugu, Nigeria, using the **Troonics** brand name. Troonics is a brand name and is not presented as an incorporated company. For privacy questions or requests, contact the operator at **volt.circuits@gmail.com**.",
];

const kPolicySections = <PolicySection>[
  PolicySection("1. Information we collect", [
    PolicyBlock.p("**Information you give us**"),
    PolicyBlock.ul([
      "**Account details:** your email address and password (if you sign up with email), or the name, email address and profile picture that Google shares with us if you sign in with Google. Passwords are handled by our authentication provider and stored only in hashed form; we never see them.",
      "**Profile:** your username, display name and optional profile picture.",
      "**Community content:** posts, questions, answers, comments, votes, bookmarks and any images you attach. If you post anonymously, other learners do not see your name, but we can still link the post to your account for safety and moderation.",
      "**Circuits and lesson content:** circuits you save in VoltSim and any lesson content you create if you are a lesson author.",
      "**AI assistant messages:** the prompts you type or dictate to the VoltSim AI assistant, the circuits it builds for you, and the conversation history.",
      "**Professional verification (certified professionals only):** if you apply to be a certified professional, your professional title and the credential document you upload. These documents are stored using Supabase Storage and are accessible only to the Volt administrator for verification. They are not shown on your public profile or made available to other learners or certified professionals.",
      "**Messages to us:** anything you send when you contact us.",
    ]),
    PolicyBlock.p("**Information created by using Volt**"),
    PolicyBlock.ul([
      "**Learning activity:** lessons completed, answers, assessment attempts and scores, XP, level, streak, badges and league.",
      "**App preferences:** settings such as VoltSim display options, notification choices and sound, stored on your device.",
      "**Technical information:** basic logs that our hosting provider keeps to run and secure the service, such as IP address, device type, app version and timestamps. If you enable push notifications, Firebase Cloud Messaging may process a device registration token and related delivery information so announcements can be sent to your device.",
    ]),
    PolicyBlock.p("**Information from your device**"),
    PolicyBlock.ul([
      "**Photos:** only the images you choose to upload. Volt does not scan your photo library.",
      "**Microphone and speech recognition:** only if you tap the dictation button in the AI assistant. Your device's speech recognition service turns your voice into text; Volt receives the text and does not store the audio.",
      "**Notifications:** if you allow them, reminders scheduled on your device and announcements from us.",
    ]),
    PolicyBlock.p("**What we do not collect.** Volt does not use advertising, does not track you across other apps or websites, does not use third-party analytics or advertising SDKs, and does not collect your precise location, contacts or health data."),
  ]),
  PolicySection("2. How we use your information", [
    PolicyBlock.ul([
      "To create and manage your account and keep you signed in.",
      "To deliver lessons, track your progress, award XP, streaks, badges and leagues, and show leaderboards.",
      "To run VoltSim, save your circuits and power the AI assistant.",
      "To run the community: showing your posts, enabling answers and votes, and moderating content (including automated moderation) to keep Volt safe and respectful.",
      "To verify certified professionals who upload lessons and verify answers.",
      "To send notifications you have enabled, such as announcements. For push delivery on supported devices, Volt uses Firebase Cloud Messaging and a device registration token.",
      "To maintain security, prevent abuse and fraud, fix bugs and improve Volt.",
      "To comply with legal obligations.",
    ]),
    PolicyBlock.p("Where data protection law requires a legal basis, we rely on: performing our contract with you (providing the app), our legitimate interests (security, moderation, improving Volt), your consent (notifications, optional uploads, microphone dictation) and legal obligation."),
  ]),
  PolicySection("3. What other people can see", [
    PolicyBlock.p("If you use Volt, some information is visible to other signed-in learners:"),
    PolicyBlock.ul([
      "**Leaderboards and public profile:** your username or display name, profile picture, XP, level, streak, league, join date and the badges you have earned. Other learners can open your profile from the leaderboard. They cannot see your email address or any private data.",
      "**Community:** your posts, answers and comments, with your name and picture unless you post anonymously.",
    ]),
    PolicyBlock.p("If you do not want to be visible on leaderboards, contact us at volt.circuits@gmail.com and we will help you."),
  ]),
  PolicySection("4. Who we share information with", [
    PolicyBlock.p("We do not sell your personal information. We share it only with:"),
    PolicyBlock.ul([
      "**Supabase**, our backend provider, which hosts our database, authentication, file storage and server functions. Professional credential documents uploaded for verification are stored in Supabase Storage and are accessible only to the Volt administrator.",
      "**Google services**, including Google Sign-In (if you choose it), the Gemini AI model that powers the VoltSim AI assistant and automated content moderation, and Firebase Cloud Messaging for push-notification delivery on supported devices. Text you send to the assistant (and relevant circuit details) is sent to Google for processing through our server. Firebase Cloud Messaging may process your device registration token and message-delivery information. Please do not put sensitive personal information in AI prompts.",
      "**RevenueCat** and **Google Play**, if you buy Volt Plus. Google Play takes the payment; we never see your card details. RevenueCat receives your Volt account ID and purchase information so we can turn your subscription on and off.",
      "**Your device's speech recognition service** (provided by Apple or Google, depending on your device) if you use voice dictation.",
      "**Other learners**, as described in section 3.",
      "**Authorities or advisers**, if we are required by law, or need to protect the rights, safety and security of our users, Volt or the public.",
      "**A successor**, if Volt is merged with or acquired by another organisation. We would tell you before your data became subject to a different policy.",
    ]),
    PolicyBlock.p("These providers process data on our behalf and under their own privacy terms."),
  ]),
  PolicySection("5. Where your information is stored", [
    PolicyBlock.p("Our providers may process and store data in countries other than yours. Where required, we rely on appropriate safeguards for international transfers, such as standard contractual clauses."),
  ]),
  PolicySection("6. How long we keep information", [
    PolicyBlock.p("We keep your account information and learning data while your account is active. When you request account deletion (see section 8), we verify and process the request within 30 days. Once deletion is completed, we delete or remove the account and the personal information associated with it, including profile information, learning data, saved circuits, AI chat history, community content and uploaded files, subject to information we are legally required or permitted to retain. Encrypted backups may retain deleted information for up to 30 days before being overwritten. We may keep limited records for longer where required by law or reasonably necessary to resolve disputes, enforce our terms or prevent abuse."),
  ]),
  PolicySection("7. Security", [
    PolicyBlock.p("We use industry-standard measures to protect your information, including encrypted connections (HTTPS/TLS), access controls on our database, and storing passwords only in hashed form. No system is perfectly secure, so we cannot guarantee absolute security. If you believe your account has been compromised, contact us right away."),
  ]),
  PolicySection("8. Your choices and rights", [
    PolicyBlock.p("Depending on where you live (including under the Nigeria Data Protection Act 2023, the GDPR, UK GDPR, CCPA/CPRA and similar laws), you may have the right to:"),
    PolicyBlock.ul([
      "access the personal information we hold about you and receive a copy;",
      "correct inaccurate information (you can edit your name and username in the app);",
      "delete your information and your account;",
      "object to or restrict certain processing, and withdraw consent at any time;",
      "data portability; and",
      "complain to your data protection authority (in Nigeria, the Nigeria Data Protection Commission).",
    ]),
    PolicyBlock.p("**Delete your account in the app:** open Profile, tap Settings, then **Delete account**, and follow the confirmation steps. **Cannot open the app?** Submit a request using our account deletion page, or email **volt.circuits@gmail.com** from the address registered to your account with the subject \"Delete my account\". We verify and process deletion requests within 30 days. The deletion page explains the information needed to submit a request."),
    PolicyBlock.p("To access your data or use any other right, email **volt.circuits@gmail.com**. We respond within 30 days. You can also turn off notifications, the microphone and photo access at any time in your device settings. We do not discriminate against you for exercising your privacy rights."),
  ]),
  PolicySection("9. Children", [
    PolicyBlock.p("Volt is intended for users aged **13 and over**, and you confirm this when you sign up. We do not knowingly collect personal information from children under 13. If you are under the age of digital consent in your country (16 in parts of the EEA) you need your parent's or guardian's permission to use Volt. If you believe a child has given us personal information, contact us and we will delete it."),
  ]),
  PolicySection("10. Third-party sites", [
    PolicyBlock.p("Volt may link to websites we do not control. We are not responsible for their privacy practices; read their policies before sharing information."),
  ]),
  PolicySection("11. Changes to this policy", [
    PolicyBlock.p("We may update this policy from time to time. If we make material changes we will notify you in the app or by email and update the \"Last updated\" date above. Continued use of Volt after a change means you accept the updated policy."),
  ]),
  PolicySection("12. Contact us", [
    PolicyBlock.p("Questions or requests about privacy: **volt.circuits@gmail.com**"),
    PolicyBlock.p("Volt is operated by an individual developer using the **Troonics** brand name, based in Nsukka, Enugu, Nigeria. Troonics is a brand name, not an incorporated company."),
    PolicyBlock.p("© 2026 Troonics. Privacy Policy · Delete your account"),
  ]),
];
