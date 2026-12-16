// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get appName => 'Volt';

  @override
  String get navLearn => 'Aprender';

  @override
  String get navLab => 'Laboratorio';

  @override
  String get navCommunity => 'Comunidad';

  @override
  String get navProfile => 'Perfil';

  @override
  String get commonCancel => 'Cancelar';

  @override
  String get settingsTitle => 'Ajustes';

  @override
  String get settingsPreferences => 'PREFERENCIAS';

  @override
  String get settingsNotifications => 'Notificaciones';

  @override
  String get settingsLanguage => 'Idioma';

  @override
  String get settingsLanguageChoose => 'Elegir idioma';

  @override
  String get settingsSoundTitle => 'Efectos de sonido';

  @override
  String get settingsSoundSubtitle =>
      'Lecciones, respuestas e insignias. VoltSim tiene su propio interruptor.';

  @override
  String get settingsCommunity => 'COMUNIDAD';

  @override
  String get settingsInstructor => 'Solicitar ser instructor verificado';

  @override
  String get settingsPrivacyAccount => 'PRIVACIDAD Y CUENTA';

  @override
  String get settingsPrivacyPolicy => 'Política de privacidad';

  @override
  String get settingsDeleteAccount => 'Eliminar cuenta';

  @override
  String get settingsLogOut => 'Cerrar sesión';

  @override
  String get authSignInSubtitle =>
      'Inicia sesión para continuar tu aprendizaje de electrónica.';

  @override
  String get authEmail => 'Correo electrónico';

  @override
  String get authPassword => 'Contraseña';

  @override
  String get authForgotPassword => '¿Olvidaste tu contraseña?';

  @override
  String get authLogIn => 'Iniciar sesión';

  @override
  String get authContinueWithGoogle => 'Continuar con Google';

  @override
  String get authSignUp => 'Registrarse';

  @override
  String get authFullName => 'Nombre completo';

  @override
  String get authConfirmPassword => 'Confirmar contraseña';

  @override
  String get authCreateAccount => 'Crear cuenta';

  @override
  String get authSignUpWithGoogle => 'Registrarse con Google';

  @override
  String get authAlreadyHaveAccount => '¿Ya tienes una cuenta?';

  @override
  String get authResetPassword => 'Restablecer contraseña';

  @override
  String get authSendLink => 'Enviar enlace';

  @override
  String get authOr => 'O';

  @override
  String get aiOfflineError =>
      'Sin conexión a Internet. Revisa tu red e inténtalo de nuevo.';

  @override
  String get aiSignInRequired => 'Inicia sesión para usar el asistente de IA.';

  @override
  String get commonClose => 'Cerrar';

  @override
  String get commonDone => 'Listo';

  @override
  String get commonTryAgain => 'Intentar de nuevo';

  @override
  String get aiHeaderDigital => 'Tu IA de VoltSim · Digital';

  @override
  String get aiHeaderAnalog => 'Tu IA de VoltSim · Analógico';

  @override
  String get aiPastChats => 'Chats anteriores';

  @override
  String get aiNewChat => 'Nuevo chat';

  @override
  String get aiSuggestExplainDigital => 'Explica qué hace mi circuito';

  @override
  String get aiSuggestCounter => 'Construye un contador binario de 2 bits';

  @override
  String get aiSuggestHalfAdder =>
      'Construye un semisumador con dos interruptores y LED';

  @override
  String get aiSuggestExplain => 'Explica mi circuito';

  @override
  String get aiSuggestWhyNot => '¿Por qué no funciona mi circuito?';

  @override
  String get aiSuggestLed9v => 'Construye un circuito con LED alimentado a 9 V';

  @override
  String get aiSuggestRcFilter => 'Construye un filtro paso bajo RC de 1 kHz';

  @override
  String get aiHi => '¡Hola, soy Volt!';

  @override
  String get aiAskIntro =>
      'Pregúntame sobre tu circuito o pídeme que construya uno.';

  @override
  String get aiCanSee =>
      'Puedo ver lo que hay en el lienzo y los últimos resultados de la simulación (pulsa primero Ejecutar para ver tensiones y corrientes). Adjunta una foto de un esquema o de un dibujo a mano y lo construiré en VoltSim, indicando todo lo que haya tenido que suponer.';

  @override
  String get aiBuildFromImage => 'Construir desde una imagen';

  @override
  String get aiCopy => 'Copiar';

  @override
  String get aiEdit => 'Editar';

  @override
  String get aiNoInternet => 'Sin conexión a Internet';

  @override
  String aiBuildError(String error) {
    return 'No pude usar ese circuito, así que no se cambió nada: $error';
  }

  @override
  String aiDiffAdd(String items) {
    return 'Añadir: $items';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Quitar: $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…y $count cambios más';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Cables: $before → $after';
  }

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Circuito propuesto — $parts piezas, $wires cables';
  }

  @override
  String get aiProposedChanges => 'Cambios propuestos para tu circuito';

  @override
  String get aiReplacesCanvas =>
      'Esto reemplaza lo que hay en el lienzo. Puedes deshacerlo.';

  @override
  String get aiTestRanFixed =>
      'Probado en el simulador. Volt encontró un problema, lo corrigió y ahora funciona sin errores.';

  @override
  String get aiTestRanClean => 'Probado en el simulador: funciona sin errores.';

  @override
  String get aiSimFound => 'La prueba en el simulador encontró';

  @override
  String get aiAssumptions => 'Suposiciones';

  @override
  String get aiDoubleCheck => 'Por favor, revísalo';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSim informó de un problema con este circuito: $message. Puedes deshacerlo.';
  }

  @override
  String get aiApply => 'Aplicar al lienzo';

  @override
  String get aiDismiss => 'Descartar';

  @override
  String get aiBuilding => 'Construyendo en VoltSim…';

  @override
  String get aiApplied => 'Aplicado';

  @override
  String get aiUndo => 'Deshacer';

  @override
  String get aiUndone => 'Deshecho';

  @override
  String get aiDismissed => 'Descartado';

  @override
  String get aiBuildItInVoltSim => 'Construir en VoltSim';

  @override
  String get aiAddImage => 'Añadir una imagen de esquema';

  @override
  String get aiAskHint => 'Pregunta a Volt';

  @override
  String get aiSpeak => 'Hablar';

  @override
  String get aiStop => 'Detener';

  @override
  String get aiSend => 'Enviar';

  @override
  String get aiListening => 'Escuchando…';

  @override
  String get aiDeleteChatTitle => '¿Eliminar este chat?';

  @override
  String aiDeleteChatBody(String title) {
    return '«$title» y todos sus mensajes se eliminarán.';
  }

  @override
  String get aiChooseGallery => 'Elegir de la galería';

  @override
  String get aiTakePhoto => 'Tomar una foto';

  @override
  String get aiMicPermission =>
      'Permite el acceso al micrófono para hablar con el asistente.';

  @override
  String get aiCouldntHear => 'No pude oírte. Inténtalo de nuevo.';

  @override
  String get aiVoiceUnavailable =>
      'La entrada de voz no está disponible. Revisa los permisos de micrófono y reconocimiento de voz.';

  @override
  String get aiPictureError => 'No se pudo usar esa imagen.';

  @override
  String get aiCopied => 'Copiado';

  @override
  String get aiStatusTesting => 'Probando el circuito en el simulador…';

  @override
  String get aiStatusFixing =>
      'Se encontró un problema. Volt lo está corrigiendo…';

  @override
  String get aiStatusTestingFixed => 'Probando el circuito corregido…';

  @override
  String get aiThanksGood => '¡Gracias por tu opinión!';

  @override
  String get aiThanksBad => 'Gracias, eso ayuda a Volt a mejorar.';

  @override
  String get aiGoodAnswer => 'Buena respuesta';

  @override
  String get aiBadAnswer => 'Mala respuesta';

  @override
  String get aiLoadError => 'Algo salió mal al cargar el circuito.';

  @override
  String get aiThinking => 'Volt está pensando…';

  @override
  String get aiStopped => 'Detenido.';

  @override
  String get aiNoSavedChats => 'Aún no hay chats guardados.';

  @override
  String get aiDeleteChatTooltip => 'Eliminar chat';

  @override
  String get commonDelete => 'Eliminar';

  @override
  String get aiAgoNow => 'ahora mismo';

  @override
  String aiAgoMin(int n) {
    return 'hace $n min';
  }

  @override
  String aiAgoHours(int n) {
    return 'hace $n h';
  }

  @override
  String aiAgoDays(int n) {
    return 'hace $n d';
  }

  @override
  String get lessonAnswerToMove => 'Responde para continuar.';

  @override
  String get lessonOutOfHeartsTitle => 'Sin corazones';

  @override
  String get lessonOutOfHeartsBody =>
      'Te quedaste sin corazones. ¿Empezar la lección de nuevo?';

  @override
  String get lessonLeave => 'Salir';

  @override
  String get lessonTryAgain => 'Intentar de nuevo';

  @override
  String get lessonNotPassedTitle => 'Aún no aprobado';

  @override
  String lessonNotPassedBody(int percent, int passMark) {
    return 'Obtuviste $percent de 100. Necesitas $passMark para aprobar y el siguiente módulo seguirá bloqueado hasta entonces. Repasa el módulo e inténtalo de nuevo.';
  }

  @override
  String get lessonQuitTitle => '¿Salir de la lección?';

  @override
  String get lessonQuitBody => 'Se perderá tu progreso en esta lección.';

  @override
  String get lessonKeepGoing => 'Seguir';

  @override
  String get lessonQuit => 'Salir';

  @override
  String get lessonCloseTooltip => 'Cerrar lección';

  @override
  String get lessonSaveErrPrevious =>
      'Termina primero las lecciones anteriores de este curso y luego repite esta para ganar su XP.';

  @override
  String get lessonSaveErrAssessment =>
      'No se pudo registrar tu aprobado. Revisa tu conexión y repite la evaluación.';

  @override
  String get lessonSaveErrUnpublished =>
      'Esta lección aún no está publicada, así que no da XP.';

  @override
  String get lessonSaveErrOffline =>
      'Sin conexión. Repite la lección cuando estés en línea para guardarla.';

  @override
  String get lessonSaveErrGeneric =>
      'No pudimos guardar tu progreso. Repite la lección para intentarlo de nuevo.';

  @override
  String get lessonAsk => 'Preguntar';

  @override
  String get lessonAskInCommunity => 'Preguntar en la comunidad';

  @override
  String get lessonHint => 'Pista';

  @override
  String get lessonSelectAllCorrect =>
      'Selecciona todas las respuestas correctas.';

  @override
  String get lessonSubmitCircuit => 'Enviar circuito';

  @override
  String get lessonCircuitMust => 'TU CIRCUITO DEBE';

  @override
  String get lessonBuildInVoltSim => 'CONSTRUIR EN VOLTSIM';

  @override
  String lessonEditCircuit(int count) {
    return 'EDITAR CIRCUITO ($count piezas enviadas)';
  }

  @override
  String get lessonFormula => 'FÓRMULA';

  @override
  String get lessonToolkitSoFar => 'Tu caja de herramientas hasta ahora';

  @override
  String get lessonUpNext => 'A CONTINUACIÓN';

  @override
  String get lessonContinue => 'CONTINUAR';

  @override
  String get lessonCheck => 'COMPROBAR';

  @override
  String get lessonResetAnswer => 'Restablecer respuesta';

  @override
  String get lessonDeleteLast => 'Borrar el último';

  @override
  String get lessonPraise1 => '¡Buen trabajo!';

  @override
  String get lessonPraise2 => '¡Bien hecho!';

  @override
  String get lessonPraise3 => '¡Correcto!';

  @override
  String get lessonPraise4 => '¡Exacto!';

  @override
  String get lessonNotQuite => 'No del todo';

  @override
  String get lessonNotMet => 'No cumplido: ';

  @override
  String get lessonCorrectAnswer => 'Respuesta correcta: ';

  @override
  String get lessonNotSureWhy => '¿No sabes por qué? ';

  @override
  String get lessonCheckWhy => 'Ver por qué…';

  @override
  String get commonRetry => 'Reintentar';

  @override
  String get labTitle => 'Laboratorio de circuitos';

  @override
  String get labLoadError => 'No se pudieron cargar tus circuitos.';

  @override
  String get labSimTitle => 'Simulador de circuitos';

  @override
  String get labSimSubtitle => 'Nuevo circuito · construye, prueba y explora';

  @override
  String labRemoveTitle(String name) {
    return '¿Quitar «$name»?';
  }

  @override
  String get labRemoveBody =>
      'Esto solo lo quita de esta lista. Un archivo que guardaste permanece donde lo pusiste.';

  @override
  String get labRemove => 'Quitar';

  @override
  String get labRemoveFromList => 'Quitar de la lista';

  @override
  String get leaderboardTitle => 'Clasificación';

  @override
  String get leaderboardEmpty => 'Aún no hay nadie en esta liga.';

  @override
  String get leaderboardFindMe => 'Encontrarme';

  @override
  String leaderboardXp(Object xp) {
    return '$xp XP';
  }

  @override
  String get leaderboardLeagues => 'Ligas';

  @override
  String get leaderboardWorldwide => 'Mundial';

  @override
  String get leaderboardAroundYou => 'A TU ALREDEDOR';

  @override
  String leaderboardYouAre(Object rank) {
    return 'ERES EL N.º $rank';
  }

  @override
  String get leaderboardTopLeague => 'Estás en la liga más alta';

  @override
  String leaderboardXpTo(Object xp, String league) {
    return '$xp XP para $league';
  }

  @override
  String get leaderboardYou => 'Tú';

  @override
  String pathComingSoon(String title) {
    return '$title llegará pronto';
  }

  @override
  String get pathOpenError =>
      'No se pudo abrir la lección. Inténtalo de nuevo.';

  @override
  String get notifIntro => 'Mantente conectado con tu camino de aprendizaje.';

  @override
  String get notifRoutine => 'TU RUTINA DE APRENDIZAJE';

  @override
  String get notifDailyReminder => 'Recordatorio diario';

  @override
  String get notifDailyReminderSub =>
      'Un empujoncito amistoso para seguir aprendiendo y mantener tu racha.';

  @override
  String get notifReminderTime => 'Hora del recordatorio';

  @override
  String get notifUpdates => 'NOVEDADES DE VOLT';

  @override
  String get notifMessages => 'Mensajes de Volt';

  @override
  String get notifMessagesSub =>
      'Anuncios y novedades personales, incluso con la app cerrada.';

  @override
  String get notifInbox => 'TU BANDEJA DE ENTRADA';

  @override
  String get notifEmptyTitle => 'Aún no hay nada aquí';

  @override
  String get notifEmptySub =>
      'Aquí aparecerán las novedades y el ánimo de Volt.';

  @override
  String get notifBlocked =>
      'Las notificaciones están bloqueadas. Permítelas para Volt en los ajustes del teléfono.';

  @override
  String get notifNotEnabled =>
      'No se activaron las notificaciones push. Permite las notificaciones para Volt en los ajustes del teléfono e inténtalo de nuevo.';

  @override
  String get deleteWarning =>
      'Esto elimina tu cuenta de forma permanente. No se puede deshacer.';

  @override
  String get deleteWhatErased => 'Qué se borrará';

  @override
  String get deleteErased1 => 'Tu perfil, XP, racha, nivel, insignias y liga';

  @override
  String get deleteErased2 =>
      'El progreso de las lecciones y los intentos de evaluación';

  @override
  String get deleteErased3 =>
      'Los circuitos guardados y los chats del asistente de IA';

  @override
  String get deleteErased4 =>
      'Tus publicaciones, comentarios, votos y archivos subidos de la comunidad';

  @override
  String get deleteErased5 =>
      'Tu acceso, por lo que ya no podrás iniciar sesión con este correo';

  @override
  String get deleteTypeConfirm => 'Escribe DELETE para confirmar';

  @override
  String get deleteButton => 'Eliminar mi cuenta permanentemente';

  @override
  String get deleteReadPrivacy => 'Leer la política de privacidad';
}
