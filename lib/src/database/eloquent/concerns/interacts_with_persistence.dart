import '../../contracts/local_model_store.dart';
import '../model.dart';
import '../../../foundation/magic.dart';
import '../../../facades/http.dart';
import '../../../network/magic_response.dart';
import '../../../facades/event.dart';
import '../../events/model_events.dart';

/// The Persistence Concern.
///
/// This mixin provides Active Record pattern methods for hybrid persistence.
/// Models can be persisted to local SQLite database, remote API, or both.
///
/// ## Usage
///
/// ```dart
/// class User extends Model with HasTimestamps, InteractsWithPersistence {
///   @override String get table => 'users';
///   @override String get resource => 'users';
/// }
///
/// // Find a user
/// final user = await User.find<User>(1);
///
/// // Get all users
/// final users = await User.all<User>();
///
/// // Save changes
/// user.name = 'New Name';
/// await user.save();
///
/// // Delete
/// await user.delete();
/// ```
///
/// ## Hybrid Persistence
///
/// By default, models use both local and remote persistence. Configure this
/// with [useLocal] and [useRemote]:
///
/// ```dart
/// class ApiOnlyModel extends Model with InteractsWithPersistence {
///   @override bool get useLocal => false;
///   @override bool get useRemote => true;
/// }
/// ```
mixin InteractsWithPersistence on Model {
  // ---------------------------------------------------------------------------
  // Validation State
  // ---------------------------------------------------------------------------

  /// Per-field validation errors from the most recent remote [save].
  ///
  /// Populated when a remote save receives a Laravel validation response
  /// (`{message: ..., errors: {field: [msg, ...]}}`, typically a 422) and reset
  /// on every remote save attempt. Always holds a deeply unmodifiable map (see
  /// [_extractValidationErrors]), so [validationErrors] hands it out directly.
  Map<String, List<String>> _validationErrors = const {};

  /// The per-field validation errors from the most recent [save].
  ///
  /// A remote save that fails with the Laravel validation shape
  /// (`{message: ..., errors: {field: [msg, ...]}}`, typically a 422) fills this
  /// map so the caller can render the messages under the matching form fields
  /// instead of a generic failure.
  ///
  /// It is cleared at the start of every remote save, so it stays empty after a
  /// remote save that succeeded or returned no field errors, and after a thrown
  /// transport error (which the caller treats as a non-field failure). A model
  /// that never saves remotely never fills it.
  ///
  /// It tracks the REMOTE leg, not [save]'s return value: a hybrid model
  /// (`useRemote` and `useLocal` both true) whose remote leg returns a 422 while
  /// its local write succeeds returns `true` from [save] with this map filled.
  /// Check it even after a save reported success when local persistence is on.
  ///
  /// Deeply unmodifiable: neither the map nor the message lists inside it can be
  /// mutated through this getter.
  Map<String, List<String>> get validationErrors => _validationErrors;

  /// The response of the most recent remote [save] or [delete].
  MagicResponse? _lastRemoteResponse;

  /// The response the most recent remote [save] or [delete] received, or
  /// `null` before one ran, when the model does not write remotely, when the
  /// driver threw instead of answering, and after a [delete] on a model that
  /// does not exist (it sends nothing).
  ///
  /// Both writes answer a bare `bool`, and a `false` from a 500 and a `false`
  /// from a request that got no readable answer (the driver's `statusCode` 0)
  /// looked the same to the caller: [validationErrors] is empty for both. This
  /// is how a caller tells them apart, typically by handing it to
  /// `ActionRequestFailed.refusalOf` so the refusal carries its status.
  MagicResponse? get lastRemoteResponse => _lastRemoteResponse;

  /// The first validation message for [field], or `null` when [field] has none.
  ///
  /// A convenience over [validationErrors] for the common form case of showing
  /// a single message per field.
  String? validationError(String field) {
    final List<String>? messages = _validationErrors[field];

    if (messages == null || messages.isEmpty) {
      return null;
    }

    return messages.first;
  }

  // ---------------------------------------------------------------------------
  // Static Factory Methods
  // ---------------------------------------------------------------------------

  /// Create a new model instance from raw attributes.
  ///
  /// This is used internally to hydrate models from database/API results.
  static T hydrate<T extends Model>(
    Map<String, dynamic> data,
    T Function() factory,
  ) {
    final model = factory();
    model.setRawAttributes(data, sync: true);
    model.exists = true;
    return model;
  }

  // ---------------------------------------------------------------------------
  // Retrieval Methods
  // ---------------------------------------------------------------------------

  /// Find a model by its primary key.
  ///
  /// Attempts local database first (if [useLocal] is true), then falls back
  /// to remote API (if [useRemote] is true). If found remotely, syncs to local.
  ///
  /// ```dart
  /// final user = await User.findById<User>(1, User.new);
  /// if (user != null) {
  ///   print(user.name);
  /// }
  /// ```
  static Future<T?> findById<T extends Model>(
    dynamic id,
    T Function() factory,
  ) async {
    final sample = factory();
    // Resolved up front: both the local read and the remote leg's sync write
    // to the store, and their catch blocks must not hide a missing one.
    final LocalModelStore? store = sample.useLocal ? _localStore() : null;

    // Try local first
    if (store != null) {
      try {
        final row = await store.find(sample.table, sample.primaryKey, id);

        if (row != null) {
          return hydrate<T>(row, factory);
        }
      } catch (_) {
        // Local failed, try remote
      }
    }

    // Try remote
    if (sample.useRemote) {
      try {
        final response = await Http.show(sample.resource, id.toString());
        if (response.successful && response.data != null) {
          final data = _extractModelData(response);
          if (data != null) {
            final model = hydrate<T>(data, factory);

            // Sync to local if enabled
            if (store != null) {
              await _syncToLocal(store, model);
            }

            return model;
          }
        }
      } catch (_) {
        // Remote failed
      }
    }

    return null;
  }

  /// Get all models.
  ///
  /// Retrieves from local database (if [useLocal] is true), or remote API
  /// (if [useRemote] is true).
  ///
  /// ```dart
  /// final users = await User.allModels<User>(User.new);
  /// for (final user in users) {
  ///   print(user.name);
  /// }
  /// ```
  static Future<List<T>> allModels<T extends Model>(
    T Function() factory,
  ) async {
    final sample = factory();
    final results = <T>[];
    // Resolved up front for the same reason as in [findById].
    final LocalModelStore? store = sample.useLocal ? _localStore() : null;

    // Try local first
    if (store != null) {
      try {
        final rows = await store.all(sample.table);
        for (final row in rows) {
          results.add(hydrate<T>(row, factory));
        }
        return results;
      } catch (_) {
        // Local failed, try remote
      }
    }

    // Try remote
    if (sample.useRemote) {
      try {
        final response = await Http.index(sample.resource);
        if (response.successful && response.data != null) {
          final items = _extractListData(response);
          for (final item in items) {
            final model = hydrate<T>(item, factory);

            // Sync to local if enabled
            if (store != null) {
              await _syncToLocal(store, model);
            }

            results.add(model);
          }
          return results;
        }
      } catch (_) {
        // Remote failed
      }
    }

    return results;
  }

  // ---------------------------------------------------------------------------
  // Persistence Methods
  // ---------------------------------------------------------------------------

  /// Save the model to the database and/or remote API.
  ///
  /// If the model already exists, it updates. Otherwise, it creates.
  /// Automatically calls [updateTimestamps] before saving.
  ///
  /// ```dart
  /// final user = User()
  ///   ..fill({'name': 'John', 'email': 'john@example.com'});
  /// await user.save();
  /// print(user.id); // The new ID
  /// ```
  Future<bool> save() async {
    // Resolved before any event or remote write, so a missing store fails the
    // save before it has half happened.
    final LocalModelStore? store = useLocal ? _localStore() : null;

    // Fire Saving event
    await Event.dispatch(ModelSaving(this));

    // Determine lifecycle
    final isCreating = !exists;
    if (isCreating) {
      await Event.dispatch(ModelCreating(this));
    } else {
      await Event.dispatch(ModelUpdating(this));
    }

    // Update timestamps (hook from HasTimestamps or base Model no-op)
    updateTimestamps();

    // Prepare data
    final data = Model.encodable(this, toArray());
    var success = false;

    // Save to remote
    if (useRemote) {
      // Drop any field errors and response from a prior save before the round
      // trip, so a throw below cannot leave a stale one describing it.
      _validationErrors = const {};
      _lastRemoteResponse = null;
      try {
        MagicResponse response;
        if (exists) {
          response = await Http.update(resource, id.toString(), data);
        } else {
          response = await Http.store(resource, data);
        }
        _lastRemoteResponse = response;

        if (response.successful) {
          success = true;
          // Update ID from response if created
          if (!exists && response.data != null) {
            final responseData = _extractModelData(response);
            if (responseData != null && responseData[primaryKey] != null) {
              id = responseData[primaryKey];
            }
          }
        } else {
          // A non-2xx (a 422 validation failure and the like) carries the
          // per-field error shape; surface it for the caller without changing
          // the bool return contract.
          _validationErrors = _extractValidationErrors(response);
        }
      } catch (_) {
        // Remote failed (transport). Leave _validationErrors empty so the
        // caller treats this as a non-field failure.
      }
    }

    // Save to local
    if (store != null) {
      try {
        if (exists) {
          await store.update(table, primaryKey, id, data);
        } else {
          final newId = await store.insert(table, data);
          id ??= newId;
        }
        success = true;
      } catch (_) {
        // Local failed
      }
    }

    if (success) {
      exists = true;
      wasRecentlyCreated = !exists;
      syncOriginal();

      // Fire post-save events
      if (isCreating) {
        await Event.dispatch(ModelCreated(this));
      } else {
        await Event.dispatch(ModelUpdated(this));
      }
      await Event.dispatch(ModelSaved(this));
    }

    return success;
  }

  /// Delete the model from the database and/or remote API.
  ///
  /// ```dart
  /// await user.delete();
  /// print(user.exists); // false
  /// ```
  Future<bool> delete() async {
    // Forget the previous response first, so the early return below cannot
    // leave a failed create's status 0 describing a delete that sent nothing.
    _lastRemoteResponse = null;
    if (!exists) return false;

    final LocalModelStore? store = useLocal ? _localStore() : null;
    var success = false;

    // Delete from remote
    if (useRemote) {
      try {
        final response = await Http.destroy(resource, id.toString());
        _lastRemoteResponse = response;
        if (response.successful) {
          success = true;
        }
      } catch (_) {
        // Remote failed
      }
    }

    // Delete from local
    if (store != null) {
      try {
        await store.delete(table, primaryKey, id);
        success = true;
      } catch (_) {
        // Local failed
      }
    }

    if (success) {
      exists = false;
      await Event.dispatch(ModelDeleted(this));
    }

    return success;
  }

  /// Refresh the model from the database/API.
  ///
  /// ```dart
  /// await user.refresh();
  /// ```
  Future<bool> refresh() async {
    if (!exists || id == null) return false;

    final LocalModelStore? store = useLocal ? _localStore() : null;

    // Try local first
    if (store != null) {
      try {
        final row = await store.find(table, primaryKey, id);
        if (row != null) {
          setRawAttributes(row, sync: true);
          return true;
        }
      } catch (_) {
        // Local failed
      }
    }

    // Try remote
    if (useRemote) {
      try {
        final response = await Http.show(resource, id.toString());
        if (response.successful && response.data != null) {
          final data = _extractModelData(response);
          if (data != null) {
            setRawAttributes(data, sync: true);
            return true;
          }
        }
      } catch (_) {
        // Remote failed
      }
    }

    return false;
  }

  // ---------------------------------------------------------------------------
  // Helper Methods
  // ---------------------------------------------------------------------------

  /// The bound [LocalModelStore].
  ///
  /// Throws a [StateError] when nothing is bound to `'local_model_store'`.
  /// Callers resolve it before their `try`, whose catch would hide the error.
  static LocalModelStore _localStore() {
    if (!Magic.bound('local_model_store')) {
      throw StateError(
        'A model with useLocal enabled needs a LocalModelStore bound to '
        '"local_model_store". Add magic_local_storage and register its '
        'service provider, or set useLocal to false.',
      );
    }

    return Magic.make<LocalModelStore>('local_model_store');
  }

  /// Sync a model pulled from the remote side into [store].
  static Future<void> _syncToLocal<T extends Model>(
    LocalModelStore store,
    T model,
  ) async {
    try {
      await store.upsert(
        model.table,
        model.primaryKey,
        model.id,
        Model.encodable(model, model.toArray()),
      );
    } catch (_) {
      // Sync failed silently
    }
  }

  /// Extract the Laravel validation error shape from a failed [response].
  ///
  /// Reads `response.data`'s `{errors: {field: [msg, ...]}}` block (the shape
  /// Laravel returns on a 422) and returns `{}` when that shape is absent, so a
  /// non-validation failure yields no field errors. Delegates the parsing to
  /// [MagicResponse.errors], the framework's canonical parser for this shape.
  ///
  /// The result is frozen at both levels: [MagicResponse.errors] builds a fresh
  /// mutable map of mutable lists, and a shallow `Map.unmodifiable` would still
  /// let a caller mutate the per-field lists it hands out.
  Map<String, List<String>> _extractValidationErrors(MagicResponse response) {
    return Map<String, List<String>>.unmodifiable({
      for (final MapEntry<String, List<String>> entry
          in response.errors.entries)
        entry.key: List<String>.unmodifiable(entry.value),
    });
  }

  /// Extract model data from API response.
  ///
  /// Handles both direct data and nested `data` key.
  static Map<String, dynamic>? _extractModelData(MagicResponse response) {
    final data = response.data;
    if (data is Map<String, dynamic>) {
      // Check for nested 'data' key (common API pattern)
      if (data.containsKey('data') && data['data'] is Map) {
        return data['data'] as Map<String, dynamic>;
      }
      return data;
    }
    return null;
  }

  /// Extract list data from API response.
  static List<Map<String, dynamic>> _extractListData(MagicResponse response) {
    final data = response.data;

    if (data is List) {
      return data.cast<Map<String, dynamic>>();
    }

    if (data is Map<String, dynamic>) {
      // Check for nested 'data' key
      if (data.containsKey('data') && data['data'] is List) {
        return (data['data'] as List).cast<Map<String, dynamic>>();
      }
    }

    return [];
  }
}
