String joinOr(List<String> names) => names.isEmpty
    ? ''
    : names.length == 1
    ? names.single
    : '${names.sublist(0, names.length - 1).join(', ')} or ${names.last}';

String joinAnd(List<String> names) => names.isEmpty
    ? ''
    : names.length == 1
    ? names.single
    : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
