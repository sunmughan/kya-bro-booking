import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Roles in the single app. Resolved from server state, never from a
/// client-settable field: Super Admin = uid listed in the
/// `config/superAdmins` allowlist doc (created once in the Firebase
/// console by the owner); Creator = a `creators/<uid>` document exists;
/// everyone else is Public.
enum AppRole { public, creator, superAdmin }

AppRole roleFor({required bool isSuperAdmin, required bool hasCreatorDoc}) {
  if (isSuperAdmin) return AppRole.superAdmin;
  if (hasCreatorDoc) return AppRole.creator;
  return AppRole.public;
}

/// Watches the signed-in user's role, re-emitting when the allowlist doc
/// or the user's creator doc changes (e.g. right after registration).
class RoleService {
  RoleService({FirebaseAuth? auth, FirebaseFirestore? db})
      : _auth = auth ?? FirebaseAuth.instance,
        _db = db ?? FirebaseFirestore.instance;

  final FirebaseAuth _auth;
  final FirebaseFirestore _db;

  Stream<AppRole> stream() {
    final controller = StreamController<AppRole>();
    StreamSubscription? allowSub;
    StreamSubscription? creatorSub;
    StreamSubscription? authSub;
    var currentUid = _auth.currentUser?.uid;
    var superUids = <String>{};
    var hasCreator = false;

    void emit() {
      if (controller.isClosed) return;
      controller.add(roleFor(
        isSuperAdmin: currentUid != null && superUids.contains(currentUid),
        hasCreatorDoc: hasCreator,
      ));
    }

    void watchCreator(String? uid) {
      creatorSub?.cancel();
      creatorSub = null;
      hasCreator = false;
      if (uid == null) return;
      creatorSub =
          _db.collection('creators').doc(uid).snapshots().listen((d) {
        hasCreator = d.exists;
        emit();
      });
    }

    allowSub = _db
        .collection('config')
        .doc('superAdmins')
        .snapshots()
        .listen((d) {
      superUids = (d.data()?['uids'] as List?)
              ?.map((e) => e.toString())
              .toSet() ??
          {};
      emit();
    });
    authSub = _auth.authStateChanges().listen((user) {
      currentUid = user?.uid;
      watchCreator(currentUid);
      emit();
    });
    watchCreator(currentUid);
    controller.onCancel = () async {
      await allowSub?.cancel();
      await creatorSub?.cancel();
      await authSub?.cancel();
    };
    return controller.stream;
  }
}

/// One impersonation session. The Super Admin acts AS the target role;
/// the target's own token or credentials are never touched.
class ImpersonatedSession {
  const ImpersonatedSession({
    required this.targetUid,
    required this.targetLabel,
    required this.targetRole,
  });

  final String targetUid;
  final String targetLabel;
  final AppRole targetRole;
}

/// Super-Admin impersonation, with a server audit trail. One instance
/// lives in the home shell; write paths check [instance] and log the
/// action while a session is active, so every action taken as someone
/// else is recorded in `impersonationAudit`.
class ImpersonationService extends ValueNotifier<ImpersonatedSession?> {
  ImpersonationService({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance,
        super(null);

  static final ImpersonationService instance = ImpersonationService();

  final FirebaseFirestore _db;

  bool get isImpersonating => value != null;

  Future<void> start({
    required String adminUid,
    required String targetUid,
    required String targetLabel,
    required AppRole targetRole,
  }) async {
    if (value != null) await stop(adminUid: adminUid);
    value = ImpersonatedSession(
      targetUid: targetUid,
      targetLabel: targetLabel,
      targetRole: targetRole,
    );
    await _audit(
      adminUid: adminUid,
      targetUid: targetUid,
      targetLabel: targetLabel,
      targetRole: targetRole,
      action: 'start',
      detail: 'Viewing as $targetLabel (${targetRole.name}).',
    );
  }

  Future<void> stop({required String adminUid}) async {
    final session = value;
    if (session == null) return;
    value = null;
    await _audit(
      adminUid: adminUid,
      targetUid: session.targetUid,
      targetLabel: session.targetLabel,
      targetRole: session.targetRole,
      action: 'end',
      detail: 'Stopped viewing as ${session.targetLabel}.',
    );
  }

  /// Fire-and-forget audit for a write done while impersonating. Never
  /// throws: a failed audit entry must not fail the action itself.
  Future<void> logAction({
    required String adminUid,
    required String action,
    String? detail,
  }) async {
    final session = value;
    if (session == null) return;
    try {
      await _audit(
        adminUid: adminUid,
        targetUid: session.targetUid,
        targetLabel: session.targetLabel,
        targetRole: session.targetRole,
        action: action,
        detail: detail,
      );
    } catch (_) {
      // Audit is best-effort; the action itself already succeeded.
    }
  }

  Future<void> _audit({
    required String adminUid,
    required String targetUid,
    required String targetLabel,
    required AppRole targetRole,
    required String action,
    String? detail,
  }) =>
      _db.collection('impersonationAudit').add({
        'adminUid': adminUid,
        'targetUid': targetUid,
        'targetLabel': targetLabel,
        'targetRole': targetRole.name,
        'action': action,
        'detail': detail,
        'createdAt': FieldValue.serverTimestamp(),
      });
}
