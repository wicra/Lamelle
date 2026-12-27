/// What the Centauri 2 says with numbers, as its own page tells it (`resources/web/elegoolink` of ElegooSlicer).
library;

import 'control.dart';

/// What is wrong, by number of `exception_status`.
const _problems = {
  101: 'Le plateau ne chauffe pas. Éteignez l’imprimante, puis vérifiez le plateau et ses câbles.',
  102: 'La sonde de température du plateau est débranchée. Éteignez l’imprimante, puis vérifiez ses câbles.',
  103: 'La buse ne chauffe pas. Éteignez l’imprimante, puis vérifiez la tête et ses câbles.',
  104: 'La sonde de température de la buse est débranchée. Éteignez l’imprimante, puis vérifiez la tête et ses câbles.',
  105: 'La sonde de température de la buse est en court-circuit. Éteignez l’imprimante, puis vérifiez ses câbles.',
  106: 'La sonde de température du plateau est en court-circuit. Éteignez l’imprimante, puis vérifiez ses câbles.',
  107: 'La tête a trop chauffé et s’est coupée. Redémarrez l’imprimante.',
  108: 'Le plateau a trop chauffé et s’est coupé. Redémarrez l’imprimante.',
  109: 'Il n’y a plus de filament. Remettez-en, puis reprenez l’impression.',
  205: 'La sonde de température du caisson est débranchée. Vérifiez ses câbles.',
  206: 'La sonde de température du caisson est en court-circuit. Vérifiez ses câbles.',
  302: 'Le moteur de l’axe X ne répond pas bien. Éteignez l’imprimante, puis vérifiez le moteur et ses câbles.',
  303: 'Le moteur de l’axe Y ne répond pas bien. Éteignez l’imprimante, puis vérifiez le moteur et ses câbles.',
  304: 'La prise d’origine de l’axe Z a échoué. Recommencez.',
  401: 'Le capteur de vibrations ne répond pas. Éteignez l’imprimante, puis vérifiez la tête.',
  502: 'La mesure du plateau a échoué : il est trop penché, ou le capteur a été dérangé. Dégagez-le, puis recommencez.',
  605: 'Le capteur de pression donne des valeurs impossibles. Vérifiez ses câbles.',
  701: 'Le ventilateur de la carte mère ne tourne pas bien. Vérifiez-le, ainsi que ses câbles.',
  702: 'Le ventilateur de la tête chauffante ne tourne pas bien. Éteignez l’imprimante, puis vérifiez-le.',
  703: 'Le ventilateur de la pièce ne tourne pas bien. Vérifiez-le, ainsi que ses câbles.',
  704: _headLink,
  705: 'Le ventilateur auxiliaire ne tourne pas bien. Vérifiez-le, ainsi que ses câbles.',
  706: 'Le ventilateur du caisson ne tourne pas bien. Vérifiez-le, ainsi que ses câbles.',
  707: _frontCover,
  708: _cutterHandle,
  709: _cutFailed,
  801: _headLink,
  802: 'Le capteur du plateau ne répond plus. Éteignez l’imprimante, puis vérifiez ses câbles.',
  803: 'Erreur grave du système. Redémarrez l’imprimante à la main.',
  901: 'Le caisson est trop chaud : le filament peut ramollir dans la tête. Ouvrez la porte ou le couvercle.',
  902: 'Le caisson a beaucoup trop chauffé. Débranchez l’imprimante.',
  903: 'La carte mère a trop chauffé. Éteignez l’imprimante et laissez-la refroidir.',
  904: 'La clé USB est pleine. Faites de la place.',
  905: 'La clé USB est illisible. Remettez-la, puis réessayez.',
  906: 'La mise à jour de l’imprimante a échoué. Recommencez-la.',
  907: 'Impression en pause : le caisson est trop chaud. Ouvrez la porte et le couvercle, puis reprenez.',
  1101: 'La trappe d’aération ne s’ouvre pas. Vérifiez que rien ne la bloque.',
  1102: 'La trappe d’aération ne se ferme pas. Vérifiez que rien ne la bloque.',
  1103: 'Le pilote du moteur X est en erreur. Redémarrez l’imprimante, puis essayez cet axe.',
  1104: 'Le pilote du moteur Y est en erreur. Redémarrez l’imprimante, puis essayez cet axe.',
  1105: 'Le pilote du moteur Z est en erreur. Redémarrez l’imprimante, puis essayez cet axe.',
  1106: 'Le pilote du moteur d’extrusion est en erreur. Redémarrez l’imprimante, puis essayez d’extruder.',
  1202: _spoolEnded,
  1203: 'Le filament n’arrive pas du Canvas à la tête : il est emmêlé, ou la bobine est coincée.',
  1204: 'Le filament n’arrive pas du Canvas à la tête : le tube en PTFE n’est peut-être pas branché.',
  1205: 'Rien ne sort de la buse : elle est peut-être bouchée.',
  1206: 'Rien ne sort de la buse : le filament est emmêlé, ou la bobine est coincée.',
  1207: 'Rien ne sort de la buse : filament emmêlé, bobine coincée ou buse bouchée.',
  1208: 'Le filament ne ressort pas de la tête : la buse est peut-être bouchée, ou le filament coincé.',
  1209: 'Le filament ne revient pas de la tête : il glisse ou se coince dans le Canvas.',
  1210: 'Le Canvas ne répond plus. Vérifiez son câble.',
  1211: _spoolEnded,
  1212: 'Le Canvas ne prend pas le filament. Retirez-le, coupez le bout bien droit, puis remettez-le.',
  1220: 'Il reste du filament dans la tête. Retirez-le à la main.',
  1231: _cutFailed,
  1232: _cutterHandle,
  1241: 'Le chargement du filament a échoué. Vérifiez que la bobine tourne librement, puis recommencez.',
  1242: _unloadFailed,
  1243: _extrusionFailed,
  1251: _unloadFailed,
  1252: _unloadFailed,
  1261: _frontCover,
  1262: _cutterHandle,
  1263: _extrusionFailed,
  1264: _extrusionFailed,
  1265: 'Le filament est resté coincé à l’entrée de la tête. Retirez-le à la main, coupez le bout bien droit, puis recommencez.',
  1266: 'Du filament est resté dans la tête ou dans le tube. Retirez-le avant de reprendre.',
  1267: 'Aucun filament n’arrive à la tête : il a pu casser dans le tube. Vérifiez avant de reprendre.',
  1300: 'Le fichier de cette impression n’est plus lisible.',
  1301: 'L’imprimante voit des fils en vrac (« spaghettis ») : la pièce s’est sans doute décollée. Regardez la caméra.',
  1302: 'Il y a un objet sur le plateau. Retirez-le.',
  1303: 'La zone à éviter n’a pas pu être enregistrée. Réessayez plus tard.',
  1304: 'La zone à éviter n’a pas pu être effacée. Réessayez plus tard.',
};

const _headLink = 'La tête ne répond plus à la carte mère. Éteignez l’imprimante, puis vérifiez les câbles.';
const _frontCover = 'Le capot de la tête est détaché. Remettez-le bien en place.';
const _cutterHandle = 'Le levier du coupe-filament ne revient pas : lui ou la lame est coincé.';
const _cutFailed = 'Le filament n’a pas été coupé. Vérifiez que la butée du coupe-filament est en place.';
const _spoolEnded = 'Une bobine du Canvas est terminée. Mettez-en une au même emplacement, puis reprenez l’impression.';
const _unloadFailed = 'La couleur précédente n’est pas ressortie de la tête. Essayez « Retirer de la buse », sinon tirez-la à la main, puis reprenez.';
const _extrusionFailed = 'Rien ne sort de la buse. Vérifiez la bobine et le tube, et que la buse n’est pas bouchée.';

/// Elegoo's servers: nothing that matters to a printer reached from here.
const _cloud = {2001, 2002, 2003, 2004};

List<String> problemsOf(Iterable<int> codes) => {
  for (final code in codes)
    if (!_cloud.contains(code)) _problems[code] ?? 'L’imprimante signale un problème (code $code). Regardez son écran.',
}.toList();

/// Why a place did not feed, by the same numbers. Null when they say nothing is wrong.
TrayTrial? trialOf(Iterable<int> codes) => switch (codes.where((c) => !_cloud.contains(c)).firstOrNull) {
  null => null,
  1203 || 1204 || 1212 || 1241 || 1267 => TrayTrial.notFed,
  1205 || 1206 || 1207 || 1243 || 1263 || 1264 || 1265 => TrayTrial.notTaken,
  1208 || 1209 || 1220 || 1242 || 1251 || 1252 || 1266 => TrayTrial.notOut,
  _ => TrayTrial.fault,
};

/// What it does, by its detailed state. Those that say no more than the state itself are left out.
const _details = {
  1045: 'Chauffe de la buse',
  1053: 'Réglage du chauffage',
  1054: 'Réglage du chauffage',
  1061: 'Chargement du filament',
  1062: 'Retrait du filament',
  1070: 'Refroidissement du caisson',
  1096: 'Refroidissement de la buse',
  1133: 'Chauffe de la buse',
  1134: 'Chargement du filament',
  1135: 'Chargement du filament',
  1143: 'Coupe du filament',
  1144: 'Retrait du filament',
  1150: 'Chargement du filament',
  1151: 'Chauffe de la buse',
  1152: 'Chargement du filament',
  1153: 'Coupe du filament',
  1154: 'Retrait du filament précédent',
  1155: 'Chargement du filament',
  1156: 'Purge du filament précédent',
  1160: 'Retrait du filament',
  1161: 'Chauffe de la buse',
  1162: 'Retrait du filament',
  1163: 'Coupe du filament',
  1164: 'Retrait du filament',
  1405: 'Chauffe du plateau',
  1503: 'Réglage du chauffage',
  1504: 'Réglage du chauffage',
  1906: 'Refroidissement du plateau',
  2401: 'Reprise de l’impression',
  2405: 'Reprise après la coupure de courant',
  2501: 'Mise en pause',
  2503: 'Arrêt de l’impression',
  2801: 'Prise d’origine',
  2901: 'Mesure du plateau',
  3000: 'Réception d’un fichier',
  3010: 'Copie d’un fichier',
  3020: 'Préparation de la vidéo',
  5934: 'Mesure des vibrations',
};

/// By state alone, when it is neither idle nor printing.
const _activities = {
  0: 'Démarrage',
  3: 'Chargement du filament',
  4: 'Retrait du filament',
  5: 'Mesure du plateau',
  6: 'Réglage du chauffage',
  7: 'Mesure des vibrations',
  8: 'Contrôle complet',
  9: 'Mise à jour de l’imprimante',
  10: 'Prise d’origine',
  11: 'Réception d’un fichier',
  12: 'Préparation de la vidéo',
  13: 'Filament en mouvement',
  14: 'Arrêt d’urgence : redémarrez l’imprimante',
  15: 'Reprise après la coupure de courant',
  16: 'Mise à jour de l’imprimante',
  17: 'Recherche d’objets sur le plateau',
};

String? activityOf(int state, int detail) => _details[detail] ?? _activities[state];

/// Why a request was refused.
const _refusals = {
  109: 'Aucun filament n’est chargé dans l’imprimante.',
  1000: 'Code d’accès refusé par l’imprimante.',
  1001: 'Cette imprimante ne connaît pas cette demande. Son logiciel est peut-être trop ancien.',
  1004: 'L’imprimante n’a pas pu écrire le fichier. Sa mémoire est peut-être pleine.',
  1007: 'L’imprimante n’a pas pu supprimer ce fichier.',
  1009: 'L’imprimante est occupée.',
  1010: 'L’imprimante n’imprime pas.',
  1014: 'L’imprimante ne sait pas lire ce fichier.',
  1017: 'Il n’y a pas de clé USB dans l’imprimante.',
  1018: 'La clé USB a été retirée.',
  1019: 'La vidéo n’a pas pu être préparée.',
  1020: 'Cette vidéo n’est plus sur l’imprimante.',
  1021: 'Ce fichier n’est plus sur l’imprimante.',
  1026: 'L’imprimante n’a pas encore mesuré son plateau. Cochez « Mesurer le plateau avant », puis recommencez.',
  1036: 'Un élément de l’imprimante attend sa mise à jour. Regardez son écran.',
};

String refusalOf(Object? code) => _refusals[code] ?? 'L’imprimante a refusé la demande (code $code).';

/// Their names, by type.
Map<String, List<String>> get spoolNames {
  final names = <String, List<String>>{};
  for (final MapEntry(key: name, value: (type, _, _, _)) in spoolKinds.entries) {
    (names[type] ??= []).add(name);
  }
  return names;
}

/// The filaments that its Canvas knows: type, number, coolest and hottest temperature.
const spoolKinds = <String, (String, String, int, int)>{
  'PLA': ('PLA', '0x0000', 190, 230),
  'PLA+': ('PLA', '0x0001', 190, 230),
  'PLA PRO': ('PLA', '0x0002', 190, 230),
  'PLA Silk': ('PLA', '0x0003', 190, 230),
  'PLA-CF': ('PLA', '0x0004', 210, 240),
  'PLA Carbon': ('PLA', '0x0005', 190, 230),
  'PLA Matte': ('PLA', '0x0006', 190, 230),
  'PLA Fluo': ('PLA', '0x0007', 190, 230),
  'PLA Wood': ('PLA', '0x0008', 190, 230),
  'PLA Basic': ('PLA', '0x0009', 190, 230),
  'RAPID PLA+': ('PLA', '0x000A', 190, 230),
  'PLA Marble': ('PLA', '0x000B', 190, 230),
  'PLA Galaxy': ('PLA', '0x000C', 190, 230),
  'PLA Red Copper': ('PLA', '0x000D', 190, 230),
  'PLA Sparkle': ('PLA', '0x000E', 190, 230),
  'PETG': ('PETG', '0x0100', 230, 260),
  'PETG-CF': ('PETG', '0x0101', 240, 270),
  'PETG-GF': ('PETG', '0x0102', 240, 270),
  'PETG PRO': ('PETG', '0x0103', 230, 260),
  'PETG Translucent': ('PETG', '0x0104', 230, 260),
  'RAPID PETG': ('PETG', '0x0105', 230, 260),
  'ABS': ('ABS', '0x0200', 240, 280),
  'ABS-GF': ('ABS', '0x0201', 240, 280),
  'TPU': ('TPU', '0x0300', 220, 240),
  'TPU 95A': ('TPU', '0x0301', 220, 240),
  'RAPID TPU 95A': ('TPU', '0x0302', 220, 240),
  'PA': ('PA', '0x0400', 260, 290),
  'PA-CF': ('PA', '0x0401', 260, 300),
  'PAHT-CF': ('PA', '0x0402', 280, 320),
  'PA6': ('PA', '0x0403', 260, 290),
  'PA6-CF': ('PA', '0x0404', 270, 310),
  'PA12': ('PA', '0x0405', 240, 270),
  'PA12-CF': ('PA', '0x0406', 260, 290),
  'CPE': ('CPE', '0x0500', 220, 250),
  'PC': ('PC', '0x0600', 260, 290),
  'PCTG': ('PC', '0x0601', 260, 290),
  'PC-FR': ('PC', '0x0602', 260, 290),
  'PVA': ('PVA', '0x0700', 180, 210),
  'ASA': ('ASA', '0x0800', 240, 280),
  'BVOH': ('BVOH', '0x0900', 190, 210),
  'EVA': ('EVA', '0x0A00', 180, 220),
  'HIPS': ('HIPS', '0x0B00', 220, 250),
  'PP': ('PP', '0x0C00', 210, 250),
  'PP-CF': ('PP', '0x0C01', 220, 260),
  'PP-GF': ('PP', '0x0C02', 230, 250),
  'PPA': ('PPA', '0x0D00', 290, 310),
  'PPA-CF': ('PPA', '0x0D01', 300, 320),
  'PPA-GF': ('PPA', '0x0D02', 290, 310),
  'PPS': ('PPS', '0x0E00', 330, 340),
  'PPS-CF': ('PPS', '0x0E01', 340, 360),
};

const spoolColors = [
  '#FFFFFF', '#BCBCBC', '#898989', '#000000', '#FCEBD7', '#D2C5A3', '#AF7832', '#7C4C00', //
  '#FFF242', '#F88D36', '#F72221', '#F95D77', '#F32FF8', '#D4B1DD', '#A03BF7', '#433089',
  '#2850DF', '#48A7FA', '#74D9F3', '#0B6283', '#0BE2A0', '#077747', '#09CC3A', '#DBF47A',
];
