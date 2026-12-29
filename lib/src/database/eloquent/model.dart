import 'dart:convert';

import 'package:flutter/foundation.dart' show internal, listEquals;

import '../../perf/magic_perf_hooks.dart';
import '../../support/carbon.dart';
import 'casts/casts_attributes.dart';
import 'casts/date_cast.dart';
import 'casts/enum_cast.dart';
import 'casts/list_cast.dart';
import 'casts/utc_datetime_cast.dart';
import 'exceptions/mass_assignment_exception.dart';

/// The base Eloquent Model.
///
/// This abstract class provides the foundation for all Magic models. It handles
/// attribute management, type casting, dirty tracking, and serialization.
///
/// ## Creating a Model
///
/// ```dart
/// class User extends Model with HasTimestamps, InteractsWithPersistence {
///   @override String get table => 'users';
///   @override String get resource => 'users';
///
///   @override
///   List<String> get fillable => ['name', 'email'];
///
///   @override
///   Map<String, String> get casts => const {
///     'seen_at': 'datetime',
///     'born_on': 'date',
///   };
///
///   // Typed accessors
///   String get name => getAttribute('name');
///   set name(String val) => setAttribute('name', val);
/// }
/// ```
///
/// ## Attribute Casting
///
/// The model automatically casts attributes based on the [casts] map:
/// - `datetime` → Carbon, an instant stored in UTC
/// - `date` → Carbon, a calendar day stored as `yyyy-MM-dd`
/// - `json` → `Map<String, dynamic>`
/// - `bool` → bool
/// - `int` → int
/// - `double` → double
abstract class Model {
  // ---------------------------------------------------------------------------
  // State
  // ---------------------------------------------------------------------------

  /// The model's current attributes.
  final Map<String, dynamic> _attributes = {};

  /// The model's original attributes (for dirty checking).
  final Map<String, dynamic> _original = {};

  /// Cast results, keyed by attribute, computed once per raw value.
  ///
  /// [getAttribute] applies the cast on every call, so a `datetime` attribute
  /// re-ran `Carbon.parse` for each read. A widget that reads
  /// `incident.startedAt` while building a row pays that per row per frame.
  /// `json` is excluded on purpose; see [getAttribute].
  ///
  /// This is deliberately NOT stored in [_attributes], which is the raw
  /// storage map that dirty tracking and [toMap] both read: a `Carbon` sitting
  /// where a String belongs would report a read as a modification and change
  /// what a save sends. It is invalidated wherever the raw value can change,
  /// which is [setAttribute] (that key) and [setRawAttributes] and [fill]
  /// (all keys).
  final Map<String, dynamic> _castCache = {};

  /// Materialised relations, keyed by attribute.
  ///
  /// Kept out of [_attributes] for the same reason as [_castCache]: that map is
  /// the raw storage dirty tracking compares and a save reads, so a `Model`
  /// sitting where a nested Map belongs made a pure READ look like a write and
  /// put a model object into `getDirty()` among storage primitives. Caching it
  /// here means the comparison is always raw against raw, on a model hydrated
  /// with `sync: true` and on one built with `fill()` alike.
  final Map<String, Object> _relationCache = {};

  /// Runtime hidden attributes.
  final Set<String> _hidden = {};

  /// Runtime visible attributes.
  final Set<String> _visible = {};

  /// Runtime appends.
  final Set<String> _appends = {};

  /// Indicates if the model exists in the database.
  bool exists = false;

  /// Indicates if the model was recently created.
  bool wasRecentlyCreated = false;

  // ---------------------------------------------------------------------------
  // Configuration (Override in subclasses)
  // ---------------------------------------------------------------------------

  /// The table associated with the model.
  String get table;

  /// The API resource name for remote operations.
  String get resource;

  /// The primary key for the model.
  String get primaryKey => 'id';

  /// Indicates if the primary key is auto-incrementing.
  bool get incrementing => true;

  /// Whether to use local database persistence.
  bool get useLocal => false;

  /// Whether to use remote API persistence.
  bool get useRemote => true;

  /// The attributes that are mass assignable.
  List<String> get fillable => [];

  /// The attributes that are guarded from mass assignment.
  ///
  /// If set to `['*']`, all attributes are guarded by default.
  List<String> get guarded => ['*'];

  /// The attributes that should be cast.
  ///
  /// Values can be either a string naming a built-in cast or an instance of
  /// [CastsAttributes] for custom behaviour (enums, value objects, lists).
  ///
  /// Built-in cast types:
  /// - `datetime` → Carbon in the device's zone, stored as UTC with
  ///   milliseconds and `Z`: [UtcDateTimeCast] by name. A value that is no
  ///   Carbon, DateTime or text is kept as it is, where the class throws.
  /// - `date` → Carbon at local midnight, stored as `yyyy-MM-dd` without a
  ///   zone, for a birthday and every other day of the calendar.
  /// - `json` → Map or List (whatever the stored JSON decodes to)
  /// - `bool` → bool
  /// - `int` → int
  /// - `double` → double
  ///
  /// Class-based casts ship with Magic: `EnumCast`, `ListCast`. Implement
  /// [CastsAttributes] to build your own.
  ///
  /// Return a const literal: [getAttribute] reads this on every call, so a
  /// non-const map literal allocates on every attribute read.
  Map<String, dynamic> get casts => const {};

  /// The model relationships for automatic casting.
  ///
  /// Define nested model relationships that should be automatically cast
  /// from API responses. The key is the attribute name, the value is a
  /// factory function that creates the related model.
  ///
  /// ```dart
  /// @override
  /// Map<String, Model Function()> get relations => {
  ///   'user': User.new,
  ///   'comments': Comment.new,
  /// };
  /// ```
  Map<String, Model Function()> get relations => {};

  /// The attributes that should be hidden for serialization.
  List<String> get hidden => [];

  /// The attributes that should be visible for serialization.
  List<String> get visible => [];

  /// The accessors to append to the model's array form.
  List<String> get appends => [];

  // ---------------------------------------------------------------------------
  // Lifecycle Hooks
  // ---------------------------------------------------------------------------

  /// Update the model's timestamps.
  ///
  /// This is a no-op in the base class. The [HasTimestamps] mixin overrides
  /// this to set `created_at` and `updated_at` automatically.
  ///
  /// Called automatically before saving.
  void updateTimestamps() {}

  // ---------------------------------------------------------------------------
  // Attribute Accessors
  // ---------------------------------------------------------------------------

  /// Get an attribute from the model.
  ///
  /// Handles type casting based on the [casts] map:
  /// - `datetime` and `date` values are converted to [Carbon]
  /// - `json` strings are decoded to Map
  dynamic getAttribute(String key) {
    final value = _attributes[key];
    final castType = casts[key];

    if (value == null) return null;

    if (castType is CastsAttributes) {
      if (MagicPerfHooks.sink != null) {
        MagicPerfHooks.emit(AttributeCast('${castType.runtimeType}'));
      }
      return castType.get(this, key, value);
    }

    // Memoised: the casts whose result is immutable, so handing the same
    // instance to two readers cannot let one of them observe the other.
    //
    // `json` is deliberately NOT among them, and that exclusion is the whole
    // reason this is a list rather than "every built-in cast". A decoded Map
    // is mutable, so a shared instance would make
    // `user.settings['theme'] = 'light'` stick for every later read while
    // `_attributes['settings']` still held the original JSON string: dirty
    // tracking would stay false and a save would send the pre-mutation value.
    // The mutation is lost either way, since nothing writes it back, but
    // without the memo it is lost visibly on the very next read instead of
    // silently at save time.
    //
    // A `CastsAttributes` instance is excluded too: it is consumer code that
    // may derive its answer from something other than this attribute, so
    // caching it would cache a decision that is not ours to make.
    final cached = _castCache[key];
    if (cached != null) return cached;

    switch (castType) {
      case 'datetime':
      case 'date':
      case 'bool':
      case 'int':
      case 'double':
        if (MagicPerfHooks.sink != null) {
          MagicPerfHooks.emit(AttributeCast(castType!));
        }
        final computed = _applyBuiltInCast(key, castType!, value);
        // A cast that changed nothing is not worth a map entry, and storing
        // it would make every plain attribute pay for the cache.
        if (!identical(computed, value)) _castCache[key] = computed;
        return computed;
      case 'json':
        // Cast on every read, cached never. See the note above.
        if (MagicPerfHooks.sink != null) {
          MagicPerfHooks.emit(AttributeCast('json'));
        }
        return _applyBuiltInCast(key, 'json', value);
      default:
        return value;
    }
  }

  /// The six built-in string casts, split out so [getAttribute] can memoise
  /// the memoisable ones without the switch appearing twice. `json` routes
  /// here too but its result is never cached; see [getAttribute].
  dynamic _applyBuiltInCast(String key, String castType, dynamic value) {
    switch (castType) {
      case 'datetime':
        return _isDateValue(value)
            ? const UtcDateTimeCast().get(this, key, value)
            : value;

      case 'date':
        return const DateCast().get(this, key, value);

      case 'json':
        if (value is Map || value is List) return value;
        if (value is String) return jsonDecode(value);
        return value;

      case 'bool':
        if (value is bool) return value;
        if (value is int) return value == 1;
        if (value is String) return value.toLowerCase() == 'true';
        return value;

      case 'int':
        if (value is int) return value;
        return int.tryParse(value.toString()) ?? value;

      case 'double':
        if (value is double) return value;
        return double.tryParse(value.toString()) ?? value;

      default:
        return value;
    }
  }

  /// Whether the `datetime` cast converts [value], rather than keeping it.
  static bool _isDateValue(Object? value) =>
      value is Carbon || value is DateTime || value is String;

  /// Set an attribute on the model.
  ///
  /// Handles type conversion for storage:
  /// - a `datetime` value becomes UTC text, a `date` value `yyyy-MM-dd`
  /// - a [Carbon] or [DateTime] on any other field becomes a bare reading of
  ///   its clock, `yyyy-MM-ddTHH:mm:ss`
  /// - [Map] values for json casts are encoded to strings
  void setAttribute(String key, dynamic value) {
    final castType = casts[key];

    // The raw value is about to change, so any memoised cast or materialised
    // relation built from it is stale. Dropping them here rather than
    // recomputing keeps the write path free of work a reader may never ask for.
    _castCache.remove(key);
    _relationCache.remove(key);

    final CastsAttributes<dynamic>? cast = switch (castType) {
      final CastsAttributes<dynamic> own => own,
      'date' => const DateCast(),
      'datetime' when _isDateValue(value) => const UtcDateTimeCast(),
      _ => null,
    };
    if (cast != null) {
      _attributes[key] = cast.set(this, key, value);
      return;
    }

    // Convert types for storage
    if (value is Carbon) {
      _attributes[key] = value.format('yyyy-MM-ddTHH:mm:ss');
    } else if (value is DateTime) {
      _attributes[key] = Carbon.fromDateTime(value)
          .format('yyyy-MM-ddTHH:mm:ss');
    } else if (castType == 'json' && (value is Map || value is List)) {
      _attributes[key] = jsonEncode(value);
    } else {
      _attributes[key] = value;
    }
  }

  // ---------------------------------------------------------------------------
  // Convenient Accessors (Alternative to typed getters/setters)
  // ---------------------------------------------------------------------------

  /// Get an attribute value with optional default and type casting.
  ///
  /// This provides a convenient way to access attributes without defining
  /// typed getters for every field.
  ///
  /// ```dart
  /// // Basic usage
  /// final name = user.get<String>('name');
  ///
  /// // With default value
  /// final name = user.get<String>('name', defaultValue: 'Unknown');
  ///
  /// // Works with cast types (datetime returns Carbon)
  /// final bornAt = user.get<Carbon>('born_at');
  ///
  /// // JSON fields return Map
  /// final settings = user.get<Map<String, dynamic>>('settings', defaultValue: {});
  /// ```
  T? get<T>(String key, {T? defaultValue}) {
    final value = getAttribute(key);
    if (value == null) return defaultValue;
    if (value is T) return value;
    return defaultValue;
  }

  /// Get a single related model.
  ///
  /// Automatically casts a Map attribute to the related model type defined
  /// in [relations]. The result is cached for subsequent access.
  ///
  /// ```dart
  /// // In Post model:
  /// @override
  /// Map<String, Model Function()> get relations => {'user': User.new};
  ///
  /// User? get user => getRelation<User>('user');
  ///
  /// // Usage:
  /// final post = await Post.find(1);
  /// print(post?.user?.name); // "John Doe"
  /// ```
  T? getRelation<T extends Model>(String key) {
    final cached = _relationCache[key];
    if (cached is T) return cached;

    final data = _attributes[key];
    if (data == null) return null;
    if (data is T) return data; // Already a model, assigned rather than loaded
    if (data is Map<String, dynamic>) {
      final factory = relations[key];
      if (factory != null) {
        final model = factory() as T;
        model.setRawAttributes(data, sync: true);
        model.exists = true;
        _relationCache[key] = model;
        return model;
      }
    }
    return null;
  }

  /// Get a list of related models.
  ///
  /// Automatically casts a List of Maps to the related model type defined
  /// in [relations]. The result is cached for subsequent access.
  ///
  /// ```dart
  /// // In Post model:
  /// @override
  /// Map<String, Model Function()> get relations => {'comments': Comment.new};
  ///
  /// List<Comment> get comments => getRelations<Comment>('comments');
  ///
  /// // Usage:
  /// final post = await Post.find(1);
  /// for (final comment in post?.comments ?? []) {
  ///   print(comment.body);
  /// }
  /// ```
  List<T> getRelations<T extends Model>(String key) {
    final cached = _relationCache[key];
    if (cached is List<T>) return cached;

    final data = _attributes[key];
    if (data == null) return [];
    if (data is List<T>) return data; // Already models, assigned not loaded
    if (data is List) {
      final factory = relations[key];
      if (factory != null) {
        final models = data
            .map((item) {
              if (item is Map<String, dynamic>) {
                final model = factory() as T;
                model.setRawAttributes(item, sync: true);
                model.exists = true;
                return model;
              }
              return null;
            })
            .whereType<T>()
            .toList();
        _relationCache[key] = models;
        return models;
      }
    }
    return [];
  }

  /// Set an attribute value.
  ///
  /// This provides a convenient way to set attributes without defining
  /// typed setters for every field.
  ///
  /// ```dart
  /// user.set('name', 'John Doe');
  /// user.set('born_at', Carbon.now());
  /// user.set('settings', {'theme': 'dark'});
  /// ```
  void set(String key, dynamic value) => setAttribute(key, value);

  /// Check if an attribute exists and is not null.
  ///
  /// ```dart
  /// if (user.has('email')) {
  ///   sendEmail(user.get<String>('email')!);
  /// }
  /// ```
  bool has(String key) =>
      _attributes.containsKey(key) && _attributes[key] != null;

  /// Get the model's primary key value.
  dynamic get id => getAttribute(primaryKey);

  /// Set the model's primary key value.
  set id(dynamic value) => setAttribute(primaryKey, value);

  /// Fill the model with an array of attributes.
  ///
  /// Only fills attributes that are in the [fillable] list, unless [fillable]
  /// is empty and [guarded] doesn't include `'*'`. Inside [unguarded] every
  /// attribute is filled.
  ///
  /// When [strict] is `true`, any attribute that fails the fillable guard
  /// throws [MassAssignmentException] instead of being silently dropped. Use
  /// strict mode when pairing with validated request data to catch schema
  /// drift early.
  void fill(Map<String, dynamic> attributes, {bool strict = false}) {
    for (final entry in attributes.entries) {
      if (_isFillable(entry.key)) {
        setAttribute(entry.key, entry.value);
      } else if (strict) {
        throw MassAssignmentException(entry.key, runtimeType);
      }
    }
  }

  /// Whether [fill] currently ignores [fillable] and [guarded] on every model.
  static bool _unguarded = false;

  /// Whether mass-assignment protection is switched off for every model.
  static bool get isUnguarded => _unguarded;

  /// Switch mass-assignment protection off for every model until [reguard].
  ///
  /// Prefer [unguarded], which scopes the switch to one callback and restores
  /// it even when the callback throws.
  static void unguard([bool state = true]) {
    _unguarded = state;
  }

  /// Switch mass-assignment protection back on for every model.
  static void reguard() {
    _unguarded = false;
  }

  /// Run [callback] with mass-assignment protection off, then restore it.
  ///
  /// Nested calls, and calls made while [unguard] is in effect, run the
  /// callback without touching the switch, so the outer scope stays
  /// unguarded. The callback must be synchronous: an async one would keep
  /// running after the guard is restored, so its `fill` calls past the first
  /// `await` would silently run guarded. That is caught by an assertion.
  static T unguarded<T>(T Function() callback) {
    if (_unguarded) {
      return _runAssertingSync(callback);
    }

    unguard();

    try {
      return _runAssertingSync(callback);
    } finally {
      reguard();
    }
  }

  /// Run [callback] and assert its result is not a [Future].
  ///
  /// Shared by both branches of [unguarded]: the nested/global-unguard early
  /// return and the scoped guard/restore path must both catch an async
  /// callback, or the assertion silently only fires from the scoped path.
  static T _runAssertingSync<T>(T Function() callback) {
    final result = callback();
    assert(
      result is! Future,
      'Model.unguarded() needs a synchronous callback; the guard is '
      'restored before an async one finishes.',
    );

    return result;
  }

  /// Determine if the given attribute is fillable.
  bool _isFillable(String key) {
    if (_unguarded) {
      return true;
    }

    // If fillable is explicitly defined, check if key is in it
    if (fillable.isNotEmpty) {
      return fillable.contains(key);
    }

    // If guarded is '*', nothing is fillable by default
    if (guarded.contains('*')) {
      return false;
    }

    // Otherwise, check if it's not guarded
    return !guarded.contains(key);
  }

  /// Get all attributes as a Map.
  Map<String, dynamic> get attributes => Map<String, dynamic>.from(_attributes);

  // ---------------------------------------------------------------------------
  // Serialization (Flutter-Familiar API)
  // ---------------------------------------------------------------------------

  /// Convert the model to a Map.
  ///
  /// This is the same as [toArray] but named to be more familiar to Flutter
  /// developers.
  ///
  /// ```dart
  /// final map = user.toMap();
  /// // {'id': 1, 'name': 'John', 'email': 'john@test.com'}
  /// ```
  Map<String, dynamic> toMap() {
    // 1. Calculate final hidden and visible sets
    final finalHidden = {...hidden, ..._hidden};
    final finalVisible = {...visible, ..._visible};

    // Remove any visible items from hidden (makeVisible removes from hidden)
    finalHidden.removeAll(finalVisible);

    // 2. Start with all attributes
    final result = <String, dynamic>{};

    for (final entry in _attributes.entries) {
      final key = entry.key;

      // If visible list is specified at the model level (not runtime), use whitelist
      if (visible.isNotEmpty) {
        // Only include if in the model's visible list OR added via makeVisible
        if (!visible.contains(key) && !_visible.contains(key)) {
          continue;
        }
      }

      // Skip if hidden (and not made visible via makeVisible)
      if (finalHidden.contains(key)) {
        continue;
      }

      result[key] = getAttribute(key);
    }

    // 3. Handle appends - add to result from attributes if they exist
    final finalAppends = {...appends, ..._appends};
    for (final key in finalAppends) {
      // Only add if not already in result and not hidden
      if (!result.containsKey(key) && !finalHidden.contains(key)) {
        final value = getAttribute(key);
        if (value != null) {
          result[key] = value;
        }
      }
    }

    // 4. Serialize values (handle nested models and Carbon)
    final serialized = <String, dynamic>{};
    for (final entry in result.entries) {
      // A relation that has been read serialises through its model, so the
      // related model's own `hidden` rules apply. One that has not been read
      // is still the raw nested Map, which is what it was before the relation
      // cache existed.
      final value = _relationCache[entry.key] ?? entry.value;
      if (value is Model) {
        serialized[entry.key] = value.toMap();
      } else if (value is List && value.isNotEmpty && value.first is Model) {
        serialized[entry.key] = value.map((m) => (m as Model).toMap()).toList();
      } else if (value is Carbon) {
        serialized[entry.key] = switch (casts[entry.key]) {
          'datetime' || UtcDateTimeCast() => UtcDateTimeCast.textOf(value),
          'date' => DateCast.textOf(value),
          _ => value.format('yyyy-MM-ddTHH:mm:ss'),
        };
      } else {
        serialized[entry.key] = value;
      }
    }

    return serialized;
  }

  /// Make attributes hidden.
  Model makeHidden(List<String> attributes) {
    _hidden.addAll(attributes);
    _visible.removeAll(attributes);
    return this;
  }

  /// Make attributes visible.
  Model makeVisible(List<String> attributes) {
    _visible.addAll(attributes);
    _hidden.removeAll(attributes);
    return this;
  }

  /// Append accessors to the model.
  Model append(List<String> attributes) {
    _appends.addAll(attributes);
    return this;
  }

  /// Alias for [toMap] - Laravel-style naming.
  Map<String, dynamic> toArray() => toMap();

  /// Convert the model to a JSON string.
  ///
  /// ```dart
  /// final json = user.toJson();
  /// // '{"id":1,"name":"John","email":"john@test.com"}'
  /// ```
  ///
  /// A value JSON cannot hold appears in its stored form, see [encodable].
  String toJson() => jsonEncode(encodable(this, toMap()));

  /// Whether the stored texts [a] and [b] of [key] say the same under the cast
  /// [model] gives it: one instant under `datetime`, one day under `date`.
  ///
  /// Static, so the name cannot meet a member of an app's model.
  @internal
  static bool isSameDate(Model model, String key, Object? a, Object? b) =>
      switch (model.casts[key]) {
        'datetime' || UtcDateTimeCast() => UtcDateTimeCast.isSameInstant(a, b),
        'date' => DateCast.isSameDay(a, b),
        _ => false,
      };

  /// [map], the answer of [model]'s [toMap], with every value JSON cannot hold
  /// in its stored form: an enum as its name, any other value as its
  /// [CastsAttributes.set] gives it. A list stays a list.
  ///
  /// A value that can be encoded is left as it is. The one other change is a
  /// name an [EnumCast] does not know, which [toMap] answers as null: it is
  /// kept, or saving the model would erase it.
  ///
  /// Static, so the name cannot meet a member of an app's model.
  @internal
  static Map<String, dynamic> encodable(
    Model model,
    Map<String, dynamic> map,
  ) => {
    for (final MapEntry(:key, :value) in map.entries)
      key:
          _encodableRelation(
            model._relationCache[key] ?? model._attributes[key],
            value,
          ) ??
          model._encodableAttribute(key, value),
  };

  /// [value] as the [related] model or models encode it, or null when it is
  /// not the map or the list of maps they were turned into.
  static Object? _encodableRelation(Object? related, Object? value) {
    if (related is Model && value is Map<String, dynamic>) {
      return encodable(related, value);
    }
    if (related is List<Model> &&
        value is List<Map<String, dynamic>> &&
        related.length == value.length) {
      return [
        for (final (int index, Model model) in related.indexed)
          encodable(model, value[index]),
      ];
    }

    return null;
  }

  Object? _encodableAttribute(String key, Object? value) {
    final Object? cast = casts[key];
    final Object? raw = _attributes[key];

    if (value == null) {
      final bool isUnknownName =
          cast is EnumCast && raw != null && getAttribute(key) == null;

      return isUnknownName ? raw : null;
    }

    if (cast is ListCast && value is List) {
      return [
        for (final item in _withUnknownNames(key, cast, value))
          _encodableValue(key, cast.inner, item),
      ];
    }

    return _encodableValue(key, cast, value);
  }

  /// [value], the list [cast] answers, with the names its enum does not know
  /// back in their place. A list [toMap] did not take from the attribute has
  /// none.
  List<dynamic> _withUnknownNames(
    String key,
    ListCast<dynamic> cast,
    List<dynamic> value,
  ) {
    final CastsAttributes<dynamic> inner = cast.inner;
    if (inner is! EnumCast || !listEquals(value, getAttribute(key) as List?)) {
      return value;
    }

    return [
      for (final item in ListCast.itemsOf(_attributes[key]))
        inner.get(this, key, item) ?? item,
    ];
  }

  Object? _encodableValue(String key, Object? cast, Object? value) {
    if (_canEncode(value)) return value;

    return cast is CastsAttributes
        ? cast.set(this, key, value)
        : _withEnumNames(value);
  }

  static bool _canEncode(Object? value) {
    if (value == null || value is String || value is num || value is bool) {
      return true;
    }

    try {
      jsonEncode(value);

      return true;
    } on JsonUnsupportedObjectError {
      return false;
    }
  }

  /// Names the enums in a value without a class-based cast, at any depth.
  static Object? _withEnumNames(Object? value) => switch (value) {
    _ when _canEncode(value) => value,
    final Enum named => named.name,
    final List<dynamic> list => list.map(_withEnumNames).toList(),
    final Map<String, dynamic> map => map.map(
      (String key, dynamic item) => MapEntry(key, _withEnumNames(item)),
    ),
    _ => value,
  };

  /// Create a model instance from a Map.
  ///
  /// This static method creates a new model instance and populates it with
  /// the given data. It bypasses the [fillable] guard for convenience.
  ///
  /// ```dart
  /// final user = User.fromMap({'id': 1, 'name': 'John'});
  /// ```
  ///
  /// Note: Subclasses should override this to return the correct type:
  /// ```dart
  /// static User fromMap(Map<String, dynamic> map) {
  ///   return User()..setRawAttributes(map, sync: true)..exists = true;
  /// }
  /// ```

  /// Create a model instance from a JSON string.
  ///
  /// ```dart
  /// final user = User.fromJson('{"id":1,"name":"John"}');
  /// ```
  ///
  /// Note: Subclasses should override this to return the correct type:
  /// ```dart
  /// static User fromJson(String json) => User.fromMap(jsonDecode(json));
  /// ```

  // ---------------------------------------------------------------------------
  // Dirty Checking
  // ---------------------------------------------------------------------------

  /// Determine if the model or a given attribute has been modified.
  ///
  /// ```dart
  /// user.name = 'New Name';
  /// print(user.isDirty()); // true
  /// print(user.isDirty('name')); // true
  /// print(user.isDirty('email')); // false
  /// ```
  bool isDirty([String? attribute]) {
    if (attribute != null) {
      return _attributes[attribute] != _original[attribute];
    }

    // Check all attributes
    for (final key in _attributes.keys) {
      if (_attributes[key] != _original[key]) {
        return true;
      }
    }

    return false;
  }

  /// Get the dirty attributes (those that have changed).
  Map<String, dynamic> getDirty() {
    final dirty = <String, dynamic>{};

    for (final key in _attributes.keys) {
      if (_attributes[key] != _original[key]) {
        dirty[key] = _attributes[key];
      }
    }

    return dirty;
  }

  /// Sync the original attributes with the current.
  ///
  /// Called after saving to mark the model as "clean".
  void syncOriginal() {
    _original.clear();
    _original.addAll(_attributes);
  }

  /// Set the model's raw attributes.
  ///
  /// Used internally when hydrating from database/API.
  void setRawAttributes(Map<String, dynamic> attributes, {bool sync = false}) {
    _attributes.clear();
    // Every memo describes a raw value that is being discarded on the next
    // line. `fill` needs no equivalent because it writes through
    // [setAttribute], which drops one key at a time.
    _castCache.clear();
    _relationCache.clear();
    _attributes.addAll(attributes);

    if (sync) {
      syncOriginal();
    }
  }

  // ---------------------------------------------------------------------------
  // Magic Methods
  // ---------------------------------------------------------------------------

  @override
  String toString() {
    return '${runtimeType.toString()}(${toJson()})';
  }
}
