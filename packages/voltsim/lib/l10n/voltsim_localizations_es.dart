// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'voltsim_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class VoltSimLocalizationsEs extends VoltSimLocalizations {
  VoltSimLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get aiAddImage => 'Añadir una imagen de esquema';

  @override
  String aiAgoDays(int n) {
    return 'hace $n d';
  }

  @override
  String aiAgoHours(int n) {
    return 'hace $n h';
  }

  @override
  String aiAgoMin(int n) {
    return 'hace $n min';
  }

  @override
  String get aiAgoNow => 'ahora mismo';

  @override
  String get aiApplied => 'Aplicado';

  @override
  String get aiApply => 'Aplicar al lienzo';

  @override
  String get aiAskHint => 'Pregunta a Volt';

  @override
  String get aiAskIntro =>
      'Pregúntame sobre tu circuito o pídeme que construya uno.';

  @override
  String get aiAssumptions => 'Suposiciones';

  @override
  String get aiBadAnswer => 'Mala respuesta';

  @override
  String aiBuildError(String error) {
    return 'No pude usar ese circuito, así que no se cambió nada: $error';
  }

  @override
  String get aiBuildFromImage => 'Construir desde una imagen';

  @override
  String get aiBuildItInVoltSim => 'Construir en VoltSim';

  @override
  String get aiBuilding => 'Construyendo en VoltSim…';

  @override
  String get aiCanSee =>
      'Puedo ver lo que hay en el lienzo y los últimos resultados de la simulación (pulsa primero Ejecutar para ver tensiones y corrientes). Adjunta una foto de un esquema o de un dibujo a mano y lo construiré en VoltSim, indicando todo lo que haya tenido que suponer.';

  @override
  String get aiChooseGallery => 'Elegir de la galería';

  @override
  String get aiCopied => 'Copiado';

  @override
  String get aiCopy => 'Copiar';

  @override
  String get aiCouldntHear => 'No pude oírte. Inténtalo de nuevo.';

  @override
  String aiDeleteChatBody(String title) {
    return '«$title» y todos sus mensajes se eliminarán.';
  }

  @override
  String get aiDeleteChatTitle => '¿Eliminar este chat?';

  @override
  String get aiDeleteChatTooltip => 'Eliminar chat';

  @override
  String aiDiffAdd(String items) {
    return 'Añadir: $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…y $count cambios más';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Quitar: $items';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Cables: $before → $after';
  }

  @override
  String get aiDismiss => 'Descartar';

  @override
  String get aiDismissed => 'Descartado';

  @override
  String get aiDoubleCheck => 'Por favor, revísalo';

  @override
  String get aiEdit => 'Editar';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSim informó de un problema con este circuito: $message. Puedes deshacerlo.';
  }

  @override
  String get aiGoodAnswer => 'Buena respuesta';

  @override
  String get aiHeaderAnalog => 'Tu IA de VoltSim · Analógico';

  @override
  String get aiHeaderDigital => 'Tu IA de VoltSim · Digital';

  @override
  String get aiHi => '¡Hola, soy Volt!';

  @override
  String get aiListening => 'Escuchando…';

  @override
  String get aiLoadError => 'Algo salió mal al cargar el circuito.';

  @override
  String get aiMicPermission =>
      'Permite el acceso al micrófono para hablar con el asistente.';

  @override
  String get aiNewChat => 'Nuevo chat';

  @override
  String get aiNoInternet => 'Sin conexión a Internet';

  @override
  String get aiNoSavedChats => 'Aún no hay chats guardados.';

  @override
  String get aiOfflineError =>
      'Sin conexión a Internet. Revisa tu red e inténtalo de nuevo.';

  @override
  String get aiPastChats => 'Chats anteriores';

  @override
  String get aiPictureError => 'No se pudo usar esa imagen.';

  @override
  String get aiProposedChanges => 'Cambios propuestos para tu circuito';

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Circuito propuesto — $parts piezas, $wires cables';
  }

  @override
  String get aiReplacesCanvas =>
      'Esto reemplaza lo que hay en el lienzo. Puedes deshacerlo.';

  @override
  String get aiSend => 'Enviar';

  @override
  String get aiSignInRequired => 'Inicia sesión para usar el asistente de IA.';

  @override
  String get aiSimFound => 'La prueba en el simulador encontró';

  @override
  String get aiSpeak => 'Hablar';

  @override
  String get aiStatusFixing =>
      'Se encontró un problema. Volt lo está corrigiendo…';

  @override
  String get aiStatusTesting => 'Probando el circuito en el simulador…';

  @override
  String get aiStatusTestingFixed => 'Probando el circuito corregido…';

  @override
  String get aiStop => 'Detener';

  @override
  String get aiStopped => 'Detenido.';

  @override
  String get aiSuggestCounter => 'Construye un contador binario de 2 bits';

  @override
  String get aiSuggestExplain => 'Explica mi circuito';

  @override
  String get aiSuggestExplainDigital => 'Explica qué hace mi circuito';

  @override
  String get aiSuggestHalfAdder =>
      'Construye un semisumador con dos interruptores y LED';

  @override
  String get aiSuggestLed9v => 'Construye un circuito con LED alimentado a 9 V';

  @override
  String get aiSuggestRcFilter => 'Construye un filtro paso bajo RC de 1 kHz';

  @override
  String get aiSuggestWhyNot => '¿Por qué no funciona mi circuito?';

  @override
  String get aiTakePhoto => 'Tomar una foto';

  @override
  String get aiTestRanClean => 'Probado en el simulador: funciona sin errores.';

  @override
  String get aiTestRanFixed =>
      'Probado en el simulador. Volt encontró un problema, lo corrigió y ahora funciona sin errores.';

  @override
  String get aiThanksBad => 'Gracias, eso ayuda a Volt a mejorar.';

  @override
  String get aiThanksGood => '¡Gracias por tu opinión!';

  @override
  String get aiThinking => 'Volt está pensando…';

  @override
  String get aiUndo => 'Deshacer';

  @override
  String get aiUndone => 'Deshecho';

  @override
  String get aiVoiceUnavailable =>
      'La entrada de voz no está disponible. Revisa los permisos de micrófono y reconocimiento de voz.';

  @override
  String get commonCancel => 'Cancelar';

  @override
  String get commonClose => 'Cerrar';

  @override
  String get commonDelete => 'Eliminar';

  @override
  String get commonDone => 'Listo';

  @override
  String get commonRetry => 'Reintentar';

  @override
  String get commonTryAgain => 'Intentar de nuevo';
}
