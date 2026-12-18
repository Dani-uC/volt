// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'voltsim_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class VoltSimLocalizationsPt extends VoltSimLocalizations {
  VoltSimLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get aiAddImage => 'Adicionar uma imagem de esquema';

  @override
  String aiAgoDays(int n) {
    return 'há $n d';
  }

  @override
  String aiAgoHours(int n) {
    return 'há $n h';
  }

  @override
  String aiAgoMin(int n) {
    return 'há $n min';
  }

  @override
  String get aiAgoNow => 'agora mesmo';

  @override
  String get aiApplied => 'Aplicado';

  @override
  String get aiApply => 'Aplicar à tela';

  @override
  String get aiAskHint => 'Pergunte ao Volt';

  @override
  String get aiAskIntro =>
      'Pergunte sobre seu circuito ou peça para eu construir um.';

  @override
  String get aiAssumptions => 'Suposições';

  @override
  String get aiBadAnswer => 'Resposta ruim';

  @override
  String aiBuildError(String error) {
    return 'Não consegui usar esse circuito, então nada foi alterado: $error';
  }

  @override
  String get aiBuildFromImage => 'Construir a partir de uma imagem';

  @override
  String get aiBuildItInVoltSim => 'Construir no VoltSim';

  @override
  String get aiBuilding => 'Construindo no VoltSim…';

  @override
  String get aiCanSee =>
      'Posso ver o que está na tela e os últimos resultados da simulação (pressione Executar primeiro para ver tensões e correntes). Anexe uma foto de um esquema ou desenho à mão e eu o construirei no VoltSim, listando tudo o que precisei supor.';

  @override
  String get aiChooseGallery => 'Escolher da galeria';

  @override
  String get aiCopied => 'Copiado';

  @override
  String get aiCopy => 'Copiar';

  @override
  String get aiCouldntHear => 'Não consegui ouvir. Tente novamente.';

  @override
  String aiDeleteChatBody(String title) {
    return '“$title” e todas as suas mensagens serão removidos.';
  }

  @override
  String get aiDeleteChatTitle => 'Excluir esta conversa?';

  @override
  String get aiDeleteChatTooltip => 'Excluir conversa';

  @override
  String aiDiffAdd(String items) {
    return 'Adicionar: $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…e mais $count alterações';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Remover: $items';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Fios: $before → $after';
  }

  @override
  String get aiDismiss => 'Dispensar';

  @override
  String get aiDismissed => 'Dispensado';

  @override
  String get aiDoubleCheck => 'Por favor, confira';

  @override
  String get aiEdit => 'Editar';

  @override
  String aiEngineProblem(String message) {
    return 'O VoltSim relatou um problema com este circuito: $message. Você pode desfazer.';
  }

  @override
  String get aiGoodAnswer => 'Boa resposta';

  @override
  String get aiHeaderAnalog => 'Sua IA do VoltSim · Analógico';

  @override
  String get aiHeaderDigital => 'Sua IA do VoltSim · Digital';

  @override
  String get aiHi => 'Oi, eu sou o Volt!';

  @override
  String get aiListening => 'Ouvindo…';

  @override
  String get aiLoadError => 'Algo deu errado ao carregar o circuito.';

  @override
  String get aiMicPermission =>
      'Permita o acesso ao microfone para falar com o assistente.';

  @override
  String get aiNewChat => 'Nova conversa';

  @override
  String get aiNoInternet => 'Sem conexão com a Internet';

  @override
  String get aiNoSavedChats => 'Nenhuma conversa salva ainda.';

  @override
  String get aiOfflineError =>
      'Sem conexão com a Internet. Verifique sua rede e tente novamente.';

  @override
  String get aiPastChats => 'Conversas anteriores';

  @override
  String get aiPictureError => 'Não foi possível usar essa imagem.';

  @override
  String get aiProposedChanges => 'Alterações propostas para o seu circuito';

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Circuito proposto — $parts peças, $wires fios';
  }

  @override
  String get aiReplacesCanvas =>
      'Isso substitui o que está na tela. Você pode desfazer.';

  @override
  String get aiSend => 'Enviar';

  @override
  String get aiSignInRequired => 'Entre para usar o assistente de IA.';

  @override
  String get aiSimFound => 'O teste no simulador encontrou';

  @override
  String get aiSpeak => 'Falar';

  @override
  String get aiStatusFixing => 'Problema encontrado. O Volt está corrigindo…';

  @override
  String get aiStatusTesting => 'Testando o circuito no simulador…';

  @override
  String get aiStatusTestingFixed => 'Testando o circuito corrigido…';

  @override
  String get aiStop => 'Parar';

  @override
  String get aiStopped => 'Interrompido.';

  @override
  String get aiSuggestCounter => 'Construa um contador binário de 2 bits';

  @override
  String get aiSuggestExplain => 'Explique meu circuito';

  @override
  String get aiSuggestExplainDigital => 'Explique o que meu circuito faz';

  @override
  String get aiSuggestHalfAdder =>
      'Construa um meio somador com duas chaves e LEDs';

  @override
  String get aiSuggestLed9v =>
      'Construa um circuito com LED alimentado por 9 V';

  @override
  String get aiSuggestRcFilter => 'Construa um filtro passa-baixa RC de 1 kHz';

  @override
  String get aiSuggestWhyNot => 'Por que meu circuito não funciona?';

  @override
  String get aiTakePhoto => 'Tirar uma foto';

  @override
  String get aiTestRanClean => 'Testado no simulador: roda sem erros.';

  @override
  String get aiTestRanFixed =>
      'Testado no simulador. O Volt encontrou um problema, corrigiu-o e agora roda sem erros.';

  @override
  String get aiThanksBad => 'Obrigado, isso ajuda o Volt a melhorar.';

  @override
  String get aiThanksGood => 'Obrigado pelo feedback!';

  @override
  String get aiThinking => 'O Volt está pensando…';

  @override
  String get aiUndo => 'Desfazer';

  @override
  String get aiUndone => 'Desfeito';

  @override
  String get aiVoiceUnavailable =>
      'A entrada de voz não está disponível. Verifique as permissões de microfone e reconhecimento de voz.';

  @override
  String get commonCancel => 'Cancelar';

  @override
  String get commonClose => 'Fechar';

  @override
  String get commonDelete => 'Excluir';

  @override
  String get commonDone => 'Concluído';

  @override
  String get commonRetry => 'Tentar novamente';

  @override
  String get commonTryAgain => 'Tentar novamente';
}
