import '../facades/lang.dart';

/// The catalogue key of the message a failed load shows when the response
/// carries none of its own (a transport failure, an error without a message).
const String loadFailedKey = 'magic.load_failed';

/// `magic.load_failed` in the current locale, or the English `Failed to load`
/// while no loaded catalogue has the key, so an app without localization reads
/// what it always did.
String loadFailedMessage() =>
    Lang.has(loadFailedKey) ? Lang.get(loadFailedKey) : 'Failed to load';
