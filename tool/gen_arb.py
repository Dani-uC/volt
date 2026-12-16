#!/usr/bin/env python3
"""Regenerates lib/l10n/app_<locale>.arb from the table below.
Add a key = add one row. Add a language = add a column + one entry in LOCALES.
Run:  python3 tool/gen_arb.py   (then `flutter gen-l10n`)."""
import json, os
LOCALES = ["en", "fr", "es", "pt", "ja", "de"]
T = {
 "appName": ("Volt","Volt","Volt","Volt","Volt","Volt"),
 "navLearn": ("Learn","Apprendre","Aprender","Aprender","学ぶ","Lernen"),
 "navLab": ("Lab","Labo","Laboratorio","Laboratório","ラボ","Labor"),
 "navCommunity": ("Community","Communauté","Comunidad","Comunidade","コミュニティ","Community"),
 "navProfile": ("Profile","Profil","Perfil","Perfil","プロフィール","Profil"),
 "commonCancel": ("Cancel","Annuler","Cancelar","Cancelar","キャンセル","Abbrechen"),
 "settingsTitle": ("Settings","Paramètres","Ajustes","Configurações","設定","Einstellungen"),
 "settingsPreferences": ("PREFERENCES","PRÉFÉRENCES","PREFERENCIAS","PREFERÊNCIAS","環境設定","PRÄFERENZEN"),
 "settingsNotifications": ("Notifications","Notifications","Notificaciones","Notificações","通知","Benachrichtigungen"),
 "settingsLanguage": ("Language","Langue","Idioma","Idioma","言語","Sprache"),
 "settingsLanguageChoose": ("Choose language","Choisir la langue","Elegir idioma","Escolher idioma","言語を選択","Sprache wählen"),
 "settingsSoundTitle": ("Sound effects","Effets sonores","Efectos de sonido","Efeitos sonoros","効果音","Soundeffekte"),
 "settingsSoundSubtitle": ("Lessons, answers and badges. VoltSim has its own switch.","Leçons, réponses et badges. VoltSim a son propre interrupteur.","Lecciones, respuestas e insignias. VoltSim tiene su propio interruptor.","Lições, respostas e emblemas. O VoltSim tem seu próprio botão.","レッスン、回答、バッジの音。VoltSimには専用のスイッチがあります。","Lektionen, Antworten und Abzeichen. VoltSim hat einen eigenen Schalter."),
 "settingsCommunity": ("COMMUNITY","COMMUNAUTÉ","COMUNIDAD","COMUNIDADE","コミュニティ","COMMUNITY"),
 "settingsInstructor": ("Apply to Become a Verified Instructor","Devenir instructeur vérifié","Solicitar ser instructor verificado","Candidatar-se a instrutor verificado","認定インストラクターに応募する","Als verifizierter Instruktor bewerben"),
 "settingsPrivacyAccount": ("PRIVACY & ACCOUNT","CONFIDENTIALITÉ ET COMPTE","PRIVACIDAD Y CUENTA","PRIVACIDADE E CONTA","プライバシーとアカウント","DATENSCHUTZ & KONTO"),
 "settingsPrivacyPolicy": ("Privacy policy","Politique de confidentialité","Política de privacidad","Política de privacidade","プライバシーポリシー","Datenschutzerklärung"),
 "settingsDeleteAccount": ("Delete account","Supprimer le compte","Eliminar cuenta","Excluir conta","アカウントを削除","Konto löschen"),
 "settingsLogOut": ("Log out","Se déconnecter","Cerrar sesión","Sair","ログアウト","Abmelden"),
 "authSignInSubtitle": ("Sign in to continue your electronics learning journey.","Connectez-vous pour poursuivre votre apprentissage de l’électronique.","Inicia sesión para continuar tu aprendizaje de electrónica.","Entre para continuar sua jornada de aprendizado em eletrônica.","ログインして、電子工学の学習を続けましょう。","Melde dich an, um deine Elektronik-Lernreise fortzusetzen."),
 "authEmail": ("Email","E-mail","Correo electrónico","E-mail","メールアドレス","E-Mail"),
 "authPassword": ("Password","Mot de passe","Contraseña","Senha","パスワード","Passwort"),
 "authForgotPassword": ("Forgot password?","Mot de passe oublié ?","¿Olvidaste tu contraseña?","Esqueceu a senha?","パスワードをお忘れですか？","Passwort vergessen?"),
 "authLogIn": ("Log in","Se connecter","Iniciar sesión","Entrar","ログイン","Anmelden"),
 "authContinueWithGoogle": ("Continue with Google","Continuer avec Google","Continuar con Google","Continuar com o Google","Googleで続行","Weiter mit Google"),
 "authSignUp": ("Sign up","S’inscrire","Registrarse","Cadastrar-se","新規登録","Registrieren"),
 "authFullName": ("Full name","Nom complet","Nombre completo","Nome completo","氏名","Vollständiger Name"),
 "authConfirmPassword": ("Confirm password","Confirmer le mot de passe","Confirmar contraseña","Confirmar senha","パスワード（確認）","Passwort bestätigen"),
 "authCreateAccount": ("Create account","Créer un compte","Crear cuenta","Criar conta","アカウントを作成","Konto erstellen"),
 "authSignUpWithGoogle": ("Sign up with Google","S’inscrire avec Google","Registrarse con Google","Cadastrar-se com o Google","Googleで登録","Mit Google registrieren"),
 "authAlreadyHaveAccount": ("Already have an account?","Vous avez déjà un compte ?","¿Ya tienes una cuenta?","Já tem uma conta?","すでにアカウントをお持ちですか？","Du hast bereits ein Konto?"),
 "authResetPassword": ("Reset password","Réinitialiser le mot de passe","Restablecer contraseña","Redefinir senha","パスワードをリセット","Passwort zurücksetzen"),
 "authSendLink": ("Send link","Envoyer le lien","Enviar enlace","Enviar link","リンクを送信","Link senden"),
 "authOr": ("OR","OU","O","OU","または","ODER"),
 "aiOfflineError": ("No internet connection. Check your network and try again.","Pas de connexion Internet. Vérifiez votre réseau et réessayez.","Sin conexión a Internet. Revisa tu red e inténtalo de nuevo.","Sem conexão com a Internet. Verifique sua rede e tente novamente.","インターネットに接続されていません。ネットワークを確認してもう一度お試しください。","Keine Internetverbindung. Prüfe dein Netzwerk und versuche es erneut."),
 "aiSignInRequired": ("Sign in to use the AI assistant.","Connectez-vous pour utiliser l’assistant IA.","Inicia sesión para usar el asistente de IA.","Entre para usar o assistente de IA.","AIアシスタントを使うにはログインしてください。","Melde dich an, um den KI-Assistenten zu nutzen."),
}
# More strings live in tool/i18n_*.py (one module per app area). Each defines
# T = {key: (en, fr, es, pt, ja, de)} and optionally PLACEHOLDERS = {key: {name: type}}.
import glob, importlib.util
PLACEHOLDERS = {}
for _f in sorted(glob.glob(os.path.join(os.path.dirname(os.path.abspath(__file__)), "i18n_*.py"))):
    _spec = importlib.util.spec_from_file_location(os.path.basename(_f)[:-3], _f)
    _m = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(_m)
    for _k, _v in _m.T.items():
        assert _k not in T, "duplicate key " + _k
        assert len(_v) == len(LOCALES), _k + ": need one value per locale"
        T[_k] = _v
    PLACEHOLDERS.update(getattr(_m, "PLACEHOLDERS", {}))
os.makedirs("lib/l10n", exist_ok=True)
for i, loc in enumerate(LOCALES):
    d = {"@@locale": loc}
    for k, v in T.items():
        d[k] = v[i]
        if loc == "en":
            meta = {"description": k}
            if k in PLACEHOLDERS:
                meta["placeholders"] = {n: {"type": t} for n, t in PLACEHOLDERS[k].items()}
            d["@"+k] = meta
    with open(f"lib/l10n/app_{loc}.arb", "w", encoding="utf-8") as f:
        json.dump(d, f, ensure_ascii=False, indent=2); f.write("\n")
print("wrote", len(LOCALES), "ARB files,", len(T), "keys")
