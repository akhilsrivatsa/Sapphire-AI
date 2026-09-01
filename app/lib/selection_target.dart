/// Whether [text] looks like a single identifier worth offering a "Track
/// state changes" action for, rather than a whole block of code --
/// deliberately conservative (letters, digits, underscore, dollar sign,
/// must not start with a digit) rather than trying to recognize every
/// language's real identifier grammar. Used to decide whether the
/// selection toolbar's "Track state changes" button appears at all.
bool looksLikeIdentifier(String text) =>
    RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$').hasMatch(text);
