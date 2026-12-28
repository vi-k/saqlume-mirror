/// What each of [named] is called where several stand together: its name, and
/// its identity after it when another one shown goes by that same name. One
/// already called by its identity says it once.
///
/// Several of one identity are not a meeting: they are one thing.
Map<K, String> namesApart<K>(
  Iterable<({K key, String name, String identity})> named,
) {
  final all = named.toList();
  final met = <String, Set<String>>{};
  for (final each in all) {
    met.putIfAbsent(each.name, () => <String>{}).add(each.identity);
  }
  return {
    for (final (:key, :name, :identity) in all)
      key: met[name]!.length > 1 && identity != name
          ? '$name · $identity'
          : name,
  };
}
