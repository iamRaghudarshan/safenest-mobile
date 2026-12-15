/// Backing up the phone's photo library. The point of the whole application.
///
/// WHY A NATIVE APP EXISTS AT ALL
/// A web page cannot read an iPhone's photo library — the file picker is the only
/// door, and above roughly a hundred photos iOS stops closing it. That was
/// measured on a real phone, in a Safari tab and in the Home-Screen copy alike,
/// with local photos and no format conversion involved. No web API raises that
/// ceiling and none can cap what the picker offers, so "back up my gallery" could
/// not be built out of a file input however it was dressed up. Everything below
/// is what having real library access buys.
///
/// WHAT MAKES THIS DIFFERENT FROM THE WEB ATTEMPT
///
///   * Nothing is selected. `PhotoManager` enumerates the library directly, so
///     the person presses one button and the app knows about every photo.
///   * It is resumable by construction. Each asset has a stable id; the ids
///     already sent are remembered, so a second run over 20,000 photos costs a
///     list comparison rather than 20,000 uploads.
///
/// WHAT IT CANNOT DO, despite what this comment used to claim
/// It does NOT run in the background. There is no WorkManager task, no
/// BGTaskScheduler identifier, no foreground service, and UIBackgroundModes
/// carries only `remote-notification` for push. A run holds a wakelock, which
/// keeps the SCREEN awake and nothing more, and PhotosHome.dispose() stops the
/// service — so pressing Back during a backup ends it. A full first run means
/// leaving the phone unlocked on this screen.
///
/// This said the opposite for months. Anyone reading it would reasonably have
/// built on top of a guarantee that was never implemented.
///
/// PACED ON PURPOSE
/// Four at a time, matching the server: measured at 7.81 photos/sec against a
/// ceiling of 8.50, where eight at a time was SLOWER. More parallelism here would
/// not make the server faster, it would just drain the battery quicker and give
/// the OS a better reason to kill us.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'api.dart';
import 'asset_file.dart';
import 'connect_route.dart';
import 'offline/store.dart';
import 'discover.dart';

enum BackupState { idle, scanning, running, paused, done, failed }

/// What happened to one photo. `already` is the one the old bool could not
/// express: the upload succeeded and yet nothing new exists on the server.
enum _Sent { stored, already, failed }

/// One photo or video on its way up, for the screen to show.
///
/// A LIST of these rather than a single "current file", because photos go up
/// FOUR at a time (a video takes the uplink to itself). A single label
/// flickered between four uploads and settled on whichever finished last,
/// which is worse than showing nothing: it looks like one photo taking an
/// age rather than four going at once.
class BackupItem {
  const BackupItem({
    required this.id,
    required this.label,
    required this.isVideo,
    this.sent = 0,
    this.total = 0,
    this.fetching = false,
    this.fetched = 0,
  });

  /// The AssetEntity id, so the screen can fetch the real thumbnail. Showing
  /// the photograph is the whole point — a filename off a camera roll
  /// ("IMG_4102.HEIC") tells nobody which picture is going up.
  final String id;
  final String label;
  final bool isVideo;
  final int sent;
  final int total;

  /// Still coming DOWN from iCloud rather than going up to the computer.
  /// Two different waits, and showing the wrong one is worse than showing
  /// nothing: an upload bar that sits at zero while Apple sends a 200 MB
  /// video looks exactly like a stall.
  final bool fetching;
  final double fetched;

  /// 0..1, or null when the size is not known yet.
  double? get fraction {
    if (total <= 0) return null;
    final f = sent / total;
    return f < 0 ? 0.0 : (f > 1 ? 1.0 : f);
  }

  BackupItem withProgress(int sentNow, int totalNow) => BackupItem(
        id: id,
        label: label,
        isVideo: isVideo,
        sent: sentNow,
        total: totalNow,
      );

  BackupItem withFetch(double progress) => BackupItem(
        id: id,
        label: label,
        isVideo: isVideo,
        fetching: true,
        fetched: progress < 0 ? 0 : (progress > 1 ? 1 : progress),
      );
}

/// Catches the one Digest a chunked sha256 emits when it is closed.
///
/// package:convert has AccumulatorSink for this, and it is not a dependency
/// of this app — adding a package to hold a single value would be a poor
/// trade for five lines.
class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest d) => value = d;
  @override
  void close() {}
}

class BackupProgress {
  const BackupProgress({
    this.state = BackupState.idle,
    this.total = 0,
    this.done = 0,
    this.skipped = 0,
    this.failed = 0,
    this.message = '',
    this.reasons = const {},
    this.retryable = 0,
    this.currentLabel = '',
    this.currentSent = 0,
    this.currentTotal = 0,
    this.inFlight = const [],
    this.libraryCount,
    this.serverCount,
  });

  final BackupState state;
  final int total;      // photos this run has to consider
  final int done;       // uploaded now
  final int skipped;    // already on the server from a previous run
  final int failed;
  final String message;

  /// Why photos did not go, and how many for each cause.
  ///
  /// This was one String, overwritten by every failure, so a run where forty
  /// photos were stuck in iCloud and three hit an expired session reported
  /// only whichever happened last. One cause is a thing you fix; "some
  /// unspecified problem" is a thing you give up on.
  final Map<String, int> reasons;

  /// How many failures are worth trying again without rescanning the library.
  final int retryable;

  /// WHICH file is going up, and how far through it is.
  ///
  /// A counter that says "12 of 400" tells you nothing while a single
  /// two-gigabyte video takes nine minutes: the number does not move, and a
  /// backup that does not move is indistinguishable from one that has died.
  /// That is exactly what was reported — "not moving". The name and the
  /// percentage are the difference between waiting and giving up.
  final String currentLabel;
  final int currentSent;
  final int currentTotal;

  /// Everything in the air right now, oldest first, so the screen can show
  /// the actual photographs rather than a name.
  final List<BackupItem> inFlight;

  /// HOW MANY ARE ON THE PHONE, and how many the computer holds. Null until
  /// each has been asked for.
  ///
  /// Both numbers were already being fetched — the library count to size the
  /// run, the server count to notice a library deleted at the computer — and
  /// neither was ever shown. So the one question they answer between them
  /// went unanswered: "my phone says one number and the computer says
  /// another, why?"
  ///
  /// THEY ARE NOT MEANT TO MATCH, and that is the point of showing both. The
  /// phone counts ASSETS; the computer stores DISTINCT CONTENT, so a photo
  /// that exists twice on the phone — a shared copy, a re-saved image, the
  /// same picture out of two apps — is one item there. A lower number on the
  /// computer is usually that, and occasionally it is something that could
  /// not be sent, which is listed underneath. Left invisible, the difference
  /// reads as loss.
  final int? libraryCount;
  final int? serverCount;

  /// 0..1 through the file being sent now, or null when nothing is in flight
  /// or its size is unknown. Null rather than 0 so the screen can tell "not
  /// started" from "started and nothing has gone yet".
  double? get currentFraction {
    if (currentTotal <= 0) return null;
    final f = currentSent / currentTotal;
    return f < 0 ? 0.0 : (f > 1 ? 1.0 : f);
  }

  int get handled => done + skipped + failed;

  /// Clamped, because a LinearProgressIndicator asserts on a value outside
  /// 0..1 and the count it is derived from comes from the phone's library —
  /// which can change under a run that takes twenty minutes. A photo deleted
  /// mid-backup would otherwise crash the screen rather than nudge the bar.
  double get fraction =>
      total == 0 ? 0 : (handled / total).clamp(0.0, 1.0).toDouble();
}

/// Where one item on the phone stands, as the phone-photos grid marks it.
enum AssetBackupState {
  /// On the computer.
  backedUp,

  /// Not tried yet; the next backup sends it.
  waiting,

  /// Tried, and it did not go (the reason is kept).
  problem,

  /// Sent before, then deleted on the computer; waiting on the person.
  deletedOnComputer,

  /// The person chose to stop backing it up.
  skipped,
}

/// Both libraries counted, photos and videos apart, and what is not yet safe.
@immutable
class BackupTally {
  const BackupTally({
    required this.phonePhotos,
    required this.phoneVideos,
    this.computerPhotos,
    this.computerVideos,
    this.waiting = const [],
    this.problem = const [],
    this.deleted = const [],
    this.skipped = const [],
  });

  final int phonePhotos;
  final int phoneVideos;

  /// Null when the computer could not be asked.
  final int? computerPhotos;
  final int? computerVideos;

  /// Asset ids in each not-backed-up state, newest first.
  final List<String> waiting;
  final List<String> problem;
  final List<String> deleted;
  final List<String> skipped;

  /// Everything still only on this phone that the backup means to protect.
  /// Skipped items are left out: the person chose that.
  int get notBackedUp => waiting.length + problem.length + deleted.length;

  /// Every id not backed up, in one list, newest first within each kind.
  List<String> get notBackedUpIds => [...problem, ...deleted, ...waiting];
}

class BackupService extends ChangeNotifier {
  // The lint wants `this._ledger`. Dart forbids a named parameter starting
  // with an underscore, so its suggestion does not compile.
  // ignore: prefer_initializing_formals
  BackupService(this._api, {OfflineStore? ledger}) : _ledger = ledger;

  final Api _api;

  /// Where "already backed up" is remembered. Optional so existing callers and
  /// tests keep working; without it the old SharedPreferences list is used.
  final OfflineStore? _ledger;
  static const _sentKey = 'backup.sent.ids';
  static const _migratedKey = 'backup.ledger.migrated';
  // Set once the one-time "fill in durations for already-uploaded videos" pass has
  // run, so it never repeats its extra hashing on later backups.
  static const _backfillKey = 'backup.durations.backfilled';
  // A newer, separate one-time pass: server-side duration re-scan from the video
  // container + phone-rendered posters for the black HEVC tiles. Separate key so
  // it runs once even for users who already passed the durations backfill.
  static const _repairKey = 'backup.videos.repaired.v1';
  // A third one-time pass: ask the computer to repair libraries stored before
  // fast-start and before HEIC classification — put HEIC photos that were stored
  // as 0:01 "videos" back to photos, and fast-start clips whose index sat at the
  // end (slow to begin playing). Separate key so it runs once even on a phone
  // that already passed v1.
  static const _repairV2Key = 'backup.videos.repaired.v2';
  // The number of items the computer held at the end of the last run. Used to spot
  // a genuine loss on the computer (the count DROPPING) without being fooled by
  // duplicate photos on the phone — see the staleness check in _runFullBackup.
  static const _lastCountKey = 'backup.server.count';

  /// WHEN A RUN LAST FINISHED. Nothing recorded this before, so the app could
  /// say how many photographs were safe but never when it had last checked —
  /// and "1,773 safe" with no date is a claim about the past tense that could
  /// be a year old.
  static const _lastRunKey = 'backup.last_run';

  /// The last time a run ended, or null if none has. Static so a screen can
  /// ask without owning a service: Home wants the time, not the engine.
  static Future<DateTime?> lastRunAt() async {
    try {
      final p = await SharedPreferences.getInstance();
      final ms = p.getInt(_lastRunKey);
      return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    } catch (_) {
      return null;
    }
  }
  static const _concurrency = 4;

  BackupProgress _p = const BackupProgress();
  BackupProgress get progress => _p;

  /// The computer found on this wifi for the current run, VERIFIED as this
  /// account's own machine (its token validates only on its own server). When set,
  /// uploads go straight to it over the LAN — roughly thirty times a tunnel
  /// transfer and, crucially, not capped by the home broadband's upload speed,
  /// which is the confirmed cause of "your computer could not be reached" on big
  /// files. Null when away from home or nothing was found; the tunnel is used then.
  Api? _lanApi;
  Api get _net => _lanApi ?? _api;

  /// Re-offer the WHOLE library only when the computer's item count has DROPPED
  /// since the last run — a genuine loss there (bin emptied, disk swapped). Pure
  /// and static so the rule can be tested without a phone. Comparing against the
  /// count of ids the phone thinks it sent was the bug: the phone counts one id
  /// per photo, the computer de-duplicates by content, so duplicates made the old
  /// test permanently true and re-hashed everything every run.
  static bool shouldReoffer(int? serverCount, int? lastCount) =>
      serverCount != null && lastCount != null && serverCount < lastCount;

  /// True when an address already points straight at a private LAN host, so there
  /// is no faster route left to discover.
  static bool looksLikeLan(String url) =>
      RegExp(r'https?://(192\.168\.|10\.|172\.(1[6-9]|2\d|3[01])\.)')
          .hasMatch(url);

  /// Ids already accepted by the server. This is what makes a repeat run cheap:
  /// a second pass over 20,000 photos is a set comparison, not 20,000 uploads.
  ///
  /// It does NOT mean the backup is automated. Nothing in this app schedules a
  /// run — there is no timer, no launch-time pass and no PhotoManager change
  /// listener. Someone has to press the button. The cheap repeat is what would
  /// MAKE an automation practical, if one is ever built.
  Set<String> _sent = {};
  bool _stop = false;

  /// Sent once, and now in the computer's Bin or gone from it. NOT sent again
  /// until the person answers: an upload of a binned photo takes it back out
  /// of the Bin, so re-sending quietly would undo a deletion made on purpose.
  static const _heldKey = 'backup.deleted.held';
  Set<String> _held = {};

  /// Why each stuck item did not go, kept across launches so the screen can
  /// show the list without running a backup first. Cleared as each one goes.
  static const _failKey = 'backup.fail.reasons';
  Map<String, String> _savedFail = {};

  /// The reason a "keep deleted" item is filed under in the skipped list.
  static const deletedOnComputerReason = 'Deleted on your computer';

  /// A run is in progress. Guards against a second loop starting over the same
  /// _sent/_failed state — the backup path's version of the gallery's "a reset
  /// is never dropped" rule. Set synchronously before the first await, because
  /// runFullBackup awaits _keepAwake() before the UI flips to running, and a
  /// fast double-tap in that gap would otherwise launch two concurrent backups.
  bool _busy = false;
  bool get busy => _busy;

  void _emit(BackupProgress p) {
    _p = p;
    notifyListeners();
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _sent = (prefs.getStringList(_sentKey) ?? const <String>[]).toSet();
    _held = (prefs.getStringList(_heldKey) ?? const <String>[]).toSet();
    try {
      final raw = prefs.getString(_failKey);
      _savedFail = raw == null
          ? {}
          : Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      _savedFail = {};
    }

    // Carry an older installation's list into the ledger once, then stop
    // reading it. Those ids know nothing about modified time or size, so they
    // go in with zeroes and are treated as "unchanged" -- upgrading must not
    // make somebody re-hash a library the phone already knew about.
    final led = _ledger;
    if (led != null && _sent.isNotEmpty && !(prefs.getBool(_migratedKey) ?? false)) {
      try {
        await led.importBackedUpIds(_sent);
        await prefs.setBool(_migratedKey, true);
      } catch (_) {
        // Not fatal: the run below still works from the old list.
      }
    }
  }

  /// Assets confirmed backed up this run, written per page rather than per
  /// photo: twenty thousand individual writes during a first backup is its own
  /// performance problem, which is why the list this replaces batched too.
  final List<({String id, int modified, int signature})> _ledgerBatch = [];

  /// Cheap identity for an asset, from metadata the phone already holds.
  ///
  /// Width, height and duration. NOT the byte size, which would be a better
  /// signal and costs the one thing the ledger exists to avoid: opening the
  /// file. Duration is in because a re-encoded video very often keeps its
  /// dimensions, and without it a shortened clip would look unchanged.
  static int _signatureOf(AssetEntity a) =>
      (a.width * 31 + a.height) * 31 + a.duration;

  /// Remember an asset with enough about it to know it has not changed.
  void _rememberAsset(AssetEntity a) {
    _sent.add(a.id);
    _savedFail.remove(a.id);
    _held.remove(a.id);
    _ledgerBatch.add((
      id: a.id,
      modified: a.modifiedDateTime.millisecondsSinceEpoch,
      signature: _signatureOf(a),
    ));
  }

  Future<void> _flush() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_sentKey, _sent.toList());
    await prefs.setStringList(_heldKey, _held.toList());
    // Capped: a reason per stuck item, and a library that cannot reach the
    // computer at all would otherwise write one for every photo it has.
    if (_savedFail.length > 3000) {
      _savedFail = Map.fromEntries(_savedFail.entries.take(3000));
    }
    await prefs.setString(_failKey, jsonEncode(_savedFail));
    final led = _ledger;
    if (led != null && _ledgerBatch.isNotEmpty) {
      try {
        await led.markBackedUp(List.of(_ledgerBatch));
        _ledgerBatch.clear();
      } catch (_) {
        // Kept for the next flush rather than dropped: losing the record means
        // reading those files again on the next run, which is the cost this
        // whole ledger exists to avoid.
      }
    }
  }

  /// Forget what has already been sent, so the next run offers everything again.
  ///
  /// WITHOUT THIS THERE IS NO WAY BACK from a deletion on the computer. This
  /// list lives on the phone and says "already backed up"; the server knowing
  /// nothing about a photo does not change it. So when photos are removed at
  /// the computer — emptying the bin there, a restore gone wrong, a disk
  /// replaced — running the backup again skips every one of them and reports a
  /// clean success, and the photos are on the phone the whole time.
  ///
  /// That happened here: an empty-bin on the computer removed a whole library,
  /// and "back up my photos" would have said "0 new, 20,000 already there".
  ///
  /// It costs a re-upload of everything, which the server de-duplicates by
  /// content hash — so anything still on the computer is recognised and
  /// nothing is stored twice. Slow, never destructive.
  Future<void> forgetSent() async {
    // Not while a backup is running. The running loop keeps its own copy of
    // this list in memory and re-persists it every page (_flush), so clearing
    // it here would look done and then silently undo itself on the next page —
    // the "reset dropped while a page is in flight" trap the gallery already
    // fixed. Stop first, reset then; never pretend to reset.
    if (_busy) {
      _emit(const BackupProgress(
          message: 'Stop the backup that is running, then reset.'));
      return;
    }
    _sent.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sentKey);
    // THE LEDGER IS THE SAME MEMORY IN A BETTER SHAPE, so it clears with it.
    // Leaving it behind would make "offer everything again" offer nothing:
    // the cheap skip would recognise every asset and the run would end
    // reporting a clean success having sent not one photo.
    try {
      await _ledger?.clearBackedUp();
      await prefs.remove(_migratedKey);
    } catch (_) {/* the list above is cleared either way */}
    _emit(const BackupProgress(
        message: 'Ready to check every photo again. Nothing has been deleted '
            'from this phone.'));
  }

  /// How many photos this phone believes are already on the computer.
  int get rememberedCount => _sent.length;


  /// Ask the server which of these it already holds, by content.
  ///
  /// Returns the asset ids to skip. Failure returns EMPTY, never throws: this
  /// is an optimisation, and a backup must still work against a server too old
  /// to answer — or one that is simply having a bad moment.
  Future<Set<String>> _serverAlreadyHas(List<AssetEntity> assets) async {
    final byHash = <String, String>{};   // hash -> asset id

    // HASH ONCE, NOT ONCE PER RUN. This is what "the backup keeps running a
    // long time" actually was.
    //
    // Asking the computer "do you already have this?" needs the file's hash,
    // and computing one reads every byte. For a photo that then uploads, that
    // read was going to happen anyway. For anything that FAILS to upload -- a
    // large video on a home upstream -- it happens again on every run for ever:
    // the file never enters the sent list, so it is re-hashed each time and
    // never gets any closer. Twenty-two failed videos is several gigabytes read
    // off the phone before a single byte is uploaded.
    //
    // A remembered hash is keyed to the file's modified time and dimensions, so
    // an edited photo is re-hashed rather than answered from a stale digest.
    final led = _ledger;
    final cached = led == null
        ? const <String, String>{}
        : await () async {
            try {
              return await led.knownHashes([
                for (final a in assets)
                  (
                    id: a.id,
                    modified: a.modifiedDateTime.millisecondsSinceEpoch,
                    signature: _signatureOf(a),
                  )
              ]);
            } catch (_) {
              return const <String, String>{};
            }
          }();

    final fresh = <({String id, int modified, int signature, String hash})>[];
    for (final a in assets) {
      final known = cached[a.id];
      if (known != null) {
        byHash[known] = a.id;
        continue;
      }
      try {
        final f = await a.originFile;
        if (f == null || !await f.exists()) continue;
        // Streamed rather than readAsBytes: a 4K video is hundreds of
        // megabytes and holding one in memory to hash it is how a phone runs
        // out, which is the thing this whole file keeps having to avoid.
        final digest = await sha256.bind(f.openRead()).first;
        final hex = digest.toString();
        byHash[hex] = a.id;
        fresh.add((
          id: a.id,
          modified: a.modifiedDateTime.millisecondsSinceEpoch,
          signature: _signatureOf(a),
          hash: hex,
        ));
      } catch (_) {
        // Unreadable here means unreadable at upload time too, and _send will
        // report it properly with a reason.
      }
    }
    if (led != null && fresh.isNotEmpty) {
      try {
        await led.rememberHashes(fresh);
      } catch (_) {
        // Only costs a re-hash next time; never a reason to fail the backup.
      }
    }
    if (byHash.isEmpty) return const {};
    try {
      final r = await _net.post('/api/gallery/have',
          {'hashes': byHash.keys.toList()});
      final have = (r is Map ? r['have'] as List? : null) ?? const [];
      // In the computer's Bin: held for the person to decide, not uploaded.
      final binned = (r is Map ? r['binned'] as List? : null) ?? const [];
      for (final h in binned) {
        final id = byHash['$h'];
        if (id != null) _held.add(id);
      }
      return {
        for (final h in have)
          if (byHash.containsKey('$h')) byHash['$h']!
      };
    } catch (_) {
      return const {};
    }
  }

  /// How many items the computer actually holds for this account. A cheap way to
  /// notice a stale "already sent" list — ask for one item and read the true total.
  /// Returns null if it cannot ask (offline, old server); the caller then keeps
  /// trusting its local list, exactly as before.
  Future<int?> _serverItemCount() async {
    try {
      final r = await _net.get('/api/gallery', {'limit': '1'});
      final t = (r is Map) ? r['total'] : null;
      if (t is int) return t;
      return int.tryParse('$t');
    } catch (_) {
      return null;
    }
  }

  /// Prefer a direct LAN route to the computer when the phone is on the same wifi.
  ///
  /// Uploads over the Cloudflare tunnel are capped by the home broadband's UPLOAD
  /// speed and time out on large files — the confirmed cause of "your computer
  /// could not be reached" during a backup. But at home the computer is right
  /// there on the LAN. `Discover` already finds it (the setup screen uses the same
  /// thing); this reuses it for the upload path.
  ///
  /// The candidate is PROVEN to be this account's own computer BEFORE the token
  /// goes anywhere near it (connect_route.dart): it must answer a fresh nonce
  /// with an HMAC only the real computer can compute. This used to verify by
  /// calling /api/auth/me WITH the token — which handed the token to whatever
  /// answered on that address, including a stranger's device on a café Wi-Fi
  /// that happened to share the home computer's IP. Best effort: any failure
  /// just leaves the tunnel in charge, exactly as before. "Never" in Profile
  /// (Connect directly on home Wi-Fi) keeps uploads on the internet too.
  Future<void> _resolveUploadRoute() async {
    _lanApi = null;
    try {
      // Already pointed at a private LAN address — the Session only does that
      // for a proven one (or an older server the person typed in themselves).
      if (looksLikeLan(_api.baseUrl)) return;
      final lan = await provenLanForUploads(
        extra: (port) async =>
            [for (final f in await Discover.onThisWifi(port: port)) f.url],
      );
      if (lan != null) _lanApi = Api(baseUrl: lan, token: _api.token);
    } catch (_) {/* discovery unavailable — the tunnel still works */}
  }

  /// Upload bytes, preferring the LAN route and falling back to the tunnel, with
  /// one retry on a no-answer.
  ///
  /// status 0 means "never got an answer" — a momentary wifi drop, or a route that
  /// changed mid-run — not necessarily a dead computer. One photo hitting that
  /// should not be stranded when the very next attempt would go through, which is
  /// the "tried multiple times, same files" complaint. Bounded on purpose: at most
  /// the LAN once, then the tunnel twice, so a genuinely-off computer still fails
  /// quickly rather than hanging on retries.
  Future<({int status, Map<String, dynamic> body})> _postUploadRaw(
      String path, List<int> body, String contentType) async {
    if (_lanApi != null) {
      final r = await _lanApi!.postRawResult(path, body, contentType);
      if (r.status != 0) return r;   // an answer, good or bad — done
      // The LAN went quiet (walked out of range?) — the tunnel is still there.
    }
    final r1 = await _api.postRawResult(path, body, contentType);
    if (r1.status != 0) return r1;
    await Future.delayed(const Duration(seconds: 1));
    return _api.postRawResult(path, body, contentType);
  }

  void stop() => _stop = true;

  /// Keep the screen on for the length of a run, and only that long.
  ///
  /// A phone dims and sleeps an idle screen after a minute or two, and that
  /// suspends the app — so a backup of a large library stopped shortly after
  /// it was started and sat there looking frozen. The only workaround was
  /// tapping the screen every minute for half an hour.
  ///
  /// Released in a `finally`, never on the happy path alone: a backup that
  /// throws must not leave the phone awake all night, because a flat battery
  /// in the morning is blamed on this app and is a fair thing to blame it for.
  Future<void> _keepAwake(bool on) async {
    try {
      await WakelockPlus.toggle(enable: on);
    } catch (_) {
      // Not worth failing a backup over. On a device that refuses it the run
      // still works; it just needs the screen touched.
    }
  }


  /// Ask for the library. Note `PermissionState.limited`: iOS lets someone grant
  /// access to a HANDFUL of photos, and an app that treats that as "granted"
  /// silently backs up four pictures and reports success. It has to be named.
  Future<PermissionState> requestAccess() =>
      PhotoManager.requestPermissionExtend();

  Future<void> runFullBackup() async {
    if (_busy) return;   // a double-tap must not launch a second loop
    _busy = true;
    await _keepAwake(true);
    try {
      await _runFullBackup();
      // One-time: fill in real durations for videos already on the computer that
      // were uploaded before the phone sent duration (they show "0:01"). Best
      // effort, after the real work, and never repeats.
      await _backfillDurations();
      // Fix the videos already on the computer: real durations from their
      // containers, and posters for the black HEVC tiles. Once, best effort.
      await _repairVideos();
    } finally {
      await _keepAwake(false);
      _busy = false;
    }
  }

  /// Send the true duration of every video to the computer, once, so clips already
  /// backed up without one stop showing "0:01". The server only fills a MISSING
  /// duration, so this can never change a video that already has the right one.
  Future<void> _backfillDurations() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_backfillKey) == true) return;
    try {
      final albums = await PhotoManager.getAssetPathList(
          onlyAll: true, type: RequestType.video);
      if (albums.isEmpty) { await prefs.setBool(_backfillKey, true); return; }
      final all = albums.first;
      final count = await all.assetCountAsync;
      const page = 200;
      for (var off = 0; off < count && !_stop; off += page) {
        final batch = await all.getAssetListRange(start: off, end: off + page);
        final map = <String, int>{};
        for (final a in batch) {
          if (a.duration <= 0) continue;
          try {
            final f = await a.originFile;
            if (f == null || !await f.exists()) continue;
            final digest = await sha256.bind(f.openRead()).first;
            map[digest.toString()] = a.duration * 1000;
          } catch (_) {/* unreadable — skip */}
        }
        if (map.isNotEmpty) {
          try {
            await _net.post('/api/gallery/backfill-durations', {'durations': map});
          } catch (_) {/* older server or offline — try next run */}
        }
      }
      if (!_stop) await prefs.setBool(_backfillKey, true);
    } catch (_) {/* best effort; a failure just means it runs again next time */}
  }

  /// Send the phone's poster for one video, keyed by the hash the server holds
  /// (`sourceHash` = sha256 of the exact bytes uploaded, the same key /have uses).
  Future<void> _sendPoster(AssetEntity asset, String sourceHash) async {
    try {
      final jpeg = await asset.thumbnailDataWithSize(
          const ThumbnailSize(1080, 1080));
      if (jpeg == null || jpeg.isEmpty) return;
      await _net.postMultipartFiles('/api/gallery/poster',
          fileField: 'file',
          files: [(name: 'poster.jpg', bytes: jpeg)],
          fields: {'source_hash': sourceHash});
    } catch (_) {/* older server, offline, or no thumbnail — never fatal */}
  }

  /// One-time repair for clips backed up before this build: ask the computer to
  /// re-read every stored video's real length from its container (fixes the
  /// "0:01" that the phone-side backfill could not, because those clips already
  /// had OpenCV's bogus value), then send a poster for each so the black tiles
  /// become real thumbnails. Runs once, after the real backup, best effort.
  Future<void> _repairVideos() async {
    final prefs = await SharedPreferences.getInstance();
    // One-time: repair libraries stored before fast-start / HEIC classification.
    // The computer walks its OWN rows, so this needs nothing per-video from the
    // phone. A separate key from v1 so it runs once even here.
    if (prefs.getBool(_repairV2Key) != true) {
      try {
        await _net.post('/api/gallery/repair-videos');
        await prefs.setBool(_repairV2Key, true);
      } catch (_) {/* older server or offline — runs again next time */}
    }
    if (prefs.getBool(_repairKey) == true) return;
    try {
      // Server-side: authoritative and needs nothing per-video from the phone.
      try {
        await _net.post('/api/gallery/rescan-durations');
      } catch (_) {/* older server — the poster pass below still helps */}

      final albums = await PhotoManager.getAssetPathList(
          onlyAll: true, type: RequestType.video);
      if (albums.isEmpty) { await prefs.setBool(_repairKey, true); return; }
      final all = albums.first;
      final count = await all.assetCountAsync;
      const page = 100;
      for (var off = 0; off < count && !_stop; off += page) {
        final batch = await all.getAssetListRange(start: off, end: off + page);
        for (final a in batch) {
          if (_stop) break;
          try {
            final f = await a.originFile;
            if (f == null || !await f.exists()) continue;
            // Stream the hash — never pull a 100 MB clip into memory here.
            final hash = (await sha256.bind(f.openRead()).first).toString();
            await _sendPoster(a, hash);
          } catch (_) {/* unreadable or iCloud-only — skip */}
        }
      }
      if (!_stop) await prefs.setBool(_repairKey, true);
    } catch (_) {/* best effort; runs again next time if it did not finish */}
  }

  Future<void> _runFullBackup() async {
    _stop = false;
    // A fresh run's failures are its own. Carrying the previous run's causes
    // over would report a problem that has just been fixed.
    _problems.clear();
    _failedAssets.clear();
    await _loadIgnored();
    _failReason.clear();
    _failDetail.clear();
    _emit(const BackupProgress(
        state: BackupState.scanning, message: 'Looking through your photos…'));

    final perm = await requestAccess();
    if (!perm.hasAccess) {
      _emit(const BackupProgress(
          state: BackupState.failed,
          message: 'SafeNest has not been allowed to see your photos. '
              'Open Settings and grant access to all photos.'));
      return;
    }
    // `hasAccess` is TRUE for PermissionState.limited — the comment on
    // requestAccess() said this had to be named and then the code did not name
    // it. iOS lets somebody grant access to a handful of chosen photos; the
    // library then reports only those, so the backup would sweep four pictures
    // out of twenty thousand and report a clean success. Nobody would look
    // again for months.
    if (perm == PermissionState.limited) {
      _emit(const BackupProgress(
          state: BackupState.failed,
          message: 'SafeNest can only see the few photos you picked, not your '
              'whole library. Settings → Privacy → Photos → SafeNest → '
              'All Photos, then run this again.'));
      return;
    }

    await load();

    // Prefer a direct LAN route to the computer for this run's uploads, so a home
    // backup is not throttled through the tunnel (see _resolveUploadRoute).
    _emit(const BackupProgress(
        state: BackupState.scanning, message: 'Looking for your computer…'));
    await _resolveUploadRoute();

    // Catch a STALE "already sent" list before trusting it to skip anything.
    //
    // That list lives on this phone and says "already backed up". If photos were
    // removed on the computer (its bin emptied, a disk swapped, a restore gone
    // wrong) every one would be skipped for ever, reported as a clean success,
    // while sitting unprotected on the phone. It is the exact failure forgetSent()
    // exists to undo, done automatically.
    //
    // The signal is the computer's item count DROPPING since the last run — not
    // being below _sent.length. The old test used _sent.length, but the phone
    // counts one id per photo while the computer de-duplicates by content, so ANY
    // duplicate photos on the phone (a shared copy, a re-saved image) made
    // serverCount < _sent.length permanently. That wiped the memory and re-hashed
    // the ENTIRE library against the server on every single run — the "re-checking
    // takes for ever, every time" complaint. A drop between runs is the honest
    // signal and still auto-undoes a real deletion; re-checking de-duplicates by
    // hash, so nothing still there is stored twice. Safe in one direction only —
    // the worst case is a needless re-check, never a skipped photo.
    final prefs = await SharedPreferences.getInstance();
    final serverCount = await _serverItemCount();
    final lastCount = prefs.getInt(_lastCountKey);
    // A drop is now CHECKED, not answered by forgetting everything: what was
    // sent and is no longer on the computer is held for the person to decide
    // on (see _checkComputerStillHas). If the check cannot finish, the count
    // is not moved on, so the next run sees the same drop and tries again.
    var countSettled = true;
    if (shouldReoffer(serverCount, lastCount)) {
      countSettled = await _checkComputerStillHas();
    }
    if (serverCount != null && countSettled) {
      await prefs.setInt(_lastCountKey, serverCount);
    }
    _serverCount = serverCount;

    // Photos AND videos. This said `RequestType.image` with the note "videos
    // are not photos and the gallery cannot store them" — true when it was
    // written, and no longer: the server takes video now, makes a still from it
    // and files it beside the photos. A backup that silently skipped every clip
    // somebody had ever taken was the largest hole in a thing called "back up
    // my phone", and nothing on screen said it was happening.
    final albums = await PhotoManager.getAssetPathList(
      onlyAll: true,
      type: RequestType.common,
    );
    if (albums.isEmpty) {
      _emit(const BackupProgress(
          state: BackupState.done,
          message: 'No photos or videos found on this phone.'));
      return;
    }

    final all = albums.first;
    final count = await all.assetCountAsync;
    _libraryCount = count;

    // Paged rather than fetched whole: asking for a list of 40,000 asset objects
    // at once is how an app gets killed on a phone with the library it most
    // needs to back up.
    const page = 200;
    var handledDone = 0, handledSkip = 0, handledFail = 0;
    _emit(BackupProgress(
        state: BackupState.running,
        total: count,
        message: 'Backing up $count photos'));

    // Emitting the current counts. Hoisted out because it has to happen in
    // THREE places, and only one of them used to do it.
    void report() => _emit(BackupProgress(
          state: BackupState.running,
          total: count,
          done: handledDone,
          skipped: handledSkip,
          failed: handledFail,
          message: 'Backing up…',
          currentLabel: _fileLabel,
          currentSent: _fileSent,
          currentTotal: _fileTotal,
          inFlight: _inFlight.values.toList(growable: false),
        ));

    // WHICH file, and how far through. A run where one two-gigabyte video
    // takes nine minutes looks identical to a dead one if all the screen has
    // is "12 of 400" — which is what was reported as "not moving".
    //
    // The per-chunk callback emits at most a few times a second: a 4 MB chunk
    // over a home connection is not fast enough to flood the UI, and throttling
    // it would only hide movement on exactly the slow transfers this exists
    // for.
    onFileStart = (label, bytes) {
      _fileLabel = label;
      _fileSent = 0;
      _fileTotal = bytes;
      report();
    };
    onFileProgress = (sent, total) {
      _fileSent = sent;
      _fileTotal = total;
      report();
    };
    onFileDone = report;

    // NEWEST FIRST, and it is the ordering Google Photos uses for a reason.
    //
    // The library comes back newest-first from the platform, and this used to
    // walk it from offset 0 upward -- which IS newest-first. Stated here rather
    // than left to be rediscovered: if a future change sorts the album or
    // reverses this loop, the photos taken this morning would be protected only
    // after everything from 2019 had finished, and on a first backup over a
    // home connection that is hours. The most recent pictures are the ones not
    // yet anywhere else, so they are the ones that matter most.
    for (var offset = 0; offset < count; offset += page) {
      if (_stop) break;
      final batch = await all.getAssetListRange(start: offset, end: offset + page);
      var todo = batch
          .where((a) => !_sent.contains(a.id) &&
              !_ignored.contains(a.id) &&
              !_held.contains(a.id))
          .toList();
      // THE CHEAP SKIP, AND THE WHOLE REASON A REPEAT BACKUP IS NOW FAST.
      //
      // Deciding "have I sent this?" used to mean opening the file and hashing
      // every byte before asking the computer -- a read of the entire library,
      // tens of gigabytes, performed to ask a question. That is what "the
      // backup keeps running for a long time" actually was.
      //
      // An asset whose id, modified time and size all match the ledger is
      // skipped here without the file being touched at all. Hashing survives
      // below for what is genuinely NEW, where the bytes have to be read anyway
      // in order to upload them.
      //
      // Modified time and size are what make it safe: an id alone would skip a
      // photo edited in place -- same id, different picture -- and it would
      // never reach the computer.
      final led = _ledger;
      if (led != null && todo.isNotEmpty) {
        try {
          final known = await led.alreadyBackedUp([
            for (final a in todo)
              (
                id: a.id,
                modified: a.modifiedDateTime.millisecondsSinceEpoch,
                signature: _signatureOf(a),
              )
          ]);
          if (known.isNotEmpty) {
            todo = todo.where((a) => !known.contains(a.id)).toList();
          }
        } catch (_) {
          // A ledger that cannot be read is no reason to skip the backup: fall
          // through and let the slower hash-and-ask path do its job.
        }
      }
      handledSkip += batch.length - todo.length;

      // ASK THE COMPUTER WHAT IT ALREADY HAS, before sending anything.
      //
      // The skip above uses a list kept on THIS phone. That list is local: a
      // reinstall, cleared app data, or the "photos missing on the computer"
      // reset all leave it empty, and the phone then has to assume it has sent
      // nothing. It would upload the entire library — gigabytes over a home
      // connection — for the computer to recognise nearly all of it and store
      // none of it. The work was always avoidable; there was simply no way to
      // ask.
      //
      // Hashing costs a read of a file that was about to be uploaded anyway,
      // and the answer is a few hundred bytes. On a library already backed up
      // this turns hours into seconds.
      if (todo.isNotEmpty) {
        final known = await _serverAlreadyHas(todo);
        if (known.isNotEmpty) {
          for (final a in todo) {
            if (known.contains(a.id)) _rememberAsset(a);
          }
          final before = todo.length;
          todo = todo.where((a) => !known.contains(a.id)).toList();
          handledSkip += before - todo.length;
        }
        // Found in the computer's Bin by that same check: waiting on the
        // person's answer, so not uploaded (counted with the skipped for the
        // bar; the Backup screen lists them on their own card).
        final beforeHeld = todo.length;
        todo = todo.where((a) => !_held.contains(a.id)).toList();
        handledSkip += beforeHeld - todo.length;
      }

      // THE PROGRESS BAR FREEZING WAS THIS.
      //
      // The only report() used to be inside the upload loop below. A page whose
      // photos are ALL already backed up has an empty `todo`, so that loop never
      // runs and nothing was emitted — `skipped` climbed by 200 in silence and
      // the bar did not move.
      //
      // Which means it looked broken on precisely the runs people do most: the
      // second one, and every one after it. A first backup uploads everything
      // and moves smoothly; a repeat backup skips nearly everything, sat at 0%
      // through the whole library, then jumped to 100% at the end.
      report();

      // Photos four at a time (measured best); a VIDEO takes the uplink to
      // itself. Four 50 MB clips sharing one home upstream each take four times
      // as long and time out — the phone reports "could not be reached" — while a
      // single one gets through (measured at 67s for 51 MB over the tunnel). So
      // videos upload one at a time and small photos still batch.
      var i = 0;
      while (i < todo.length) {
        if (_stop) break;
        final wantVideo = todo[i].type == AssetType.video;
        final cap = wantVideo ? 1 : _concurrency;
        final slice = <AssetEntity>[];
        while (slice.length < cap &&
            i < todo.length &&
            (todo[i].type == AssetType.video) == wantVideo) {
          slice.add(todo[i]);
          i++;
        }
        final results = await Future.wait(slice.map(_send));
        for (var k = 0; k < results.length; k++) {
          switch (results[k]) {
            case _Sent.stored:
              handledDone++;
            case _Sent.already:
              // Already on the server. Counted with the ones skipped locally,
              // because to the person watching they are the same thing: not a
              // new photo.
              handledSkip++;
            case _Sent.failed:
              handledFail++;
              // Kept so "try these again" does not mean "walk the library
              // again".
              _failedAssets.add(slice[k]);
          }
        }
        report();
      }
      await _flush();
      report();
    }

    // ONE MORE TRY FOR WHAT IS STUCK IN iCLOUD, ON WI-FI. A large original
    // often fails to come down once and arrives on the second ask; on mobile
    // data it is not worth the cost, and the next run tries again anyway.
    if (!_stop) {
      final fromCloud = _failedAssets
          .where((a) => (_failReason[a.id] ?? '').contains('iCloud'))
          .toList();
      if (fromCloud.isNotEmpty && await _onWifi()) {
        for (final a in fromCloud) {
          if (_stop) break;
          final why = _failReason[a.id];
          if (why != null && (_problems[why] ?? 0) > 0) {
            _problems[why] = _problems[why]! - 1;
            if (_problems[why] == 0) _problems.remove(why);
          }
          final r = await _send(a);
          if (r != _Sent.failed) {
            _failedAssets.removeWhere((f) => f.id == a.id);
            _failReason.remove(a.id);
            handledFail--;
            if (r == _Sent.stored) {
              handledDone++;
            } else {
              handledSkip++;
            }
          }
          report();
        }
      }
    }

    _noteFailures();
    await _flush();
    await _reportFailures();
    // The count is re-read AFTER this run's own uploads. The one stored at
    // the start leaves them out, so binning on the computer no more photos
    // than this run sent never showed as a drop: 3 sent on 13 Dec, the same 3
    // binned on 14 Dec, and the next run saw the start count unchanged, kept
    // trusting "already sent" and never offered them again.
    final after = await _serverItemCount();
    if (after != null && countSettled) await prefs.setInt(_lastCountKey, after);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_lastRunKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {
      // A missing timestamp hides one line on Home. It must never fail a run.
    }

    // A run where NOTHING got through is a failure, not a success with a small
    // number in it. The old message was "Backed up. 0 new, 0 already there."
    // whatever had happened — so an expired session, a lapsed licence or a
    // sleeping laptop all read as a completed backup, and the photos were not
    // there. That is the worst outcome this app can produce: it is the one
    // screen whose entire promise is "your photos are safe now".
    final nothingWorked = handledFail > 0 && handledDone == 0;
    final someFailed = handledFail > 0;

    _emit(BackupProgress(
      state: _stop
          ? BackupState.paused
          : nothingWorked
              ? BackupState.failed
              : BackupState.done,
      total: count,
      done: handledDone,
      skipped: handledSkip,
      failed: handledFail,
      reasons: Map.unmodifiable(_problems),
      retryable: _failedAssets.length,
      // Both totals survive onto the finished state, which is where
      // somebody actually compares them.
      libraryCount: _libraryCount,
      serverCount: _serverCount,
      message: _stop
          ? 'Stopped — nothing is lost, it carries on from here next time.'
          : nothingWorked
              ? 'Nothing could be backed up.'
              : someFailed
                  // Named, and the count kept, so a partial run cannot pass for
                  // a whole one. They are not marked sent, so they can be tried
                  // again without rescanning anything.
                  ? '$handledDone backed up, $handledSkip already there, '
                      '$handledFail could not be sent.'
                  : 'Backed up. $handledDone new, $handledSkip already there.',
    ));
    unawaited(refreshTally());
  }

  /// Try only the photos that did not go.
  ///
  /// Almost every backup failure here is one cause affecting many photos — a
  /// sleeping computer, an expired session, a licence needing attention — and
  /// all of them are fixed in seconds. Making someone re-run the whole library
  /// to find out whether it worked is what turns a ten-second fix into "the
  /// backup is broken". This walks only what failed, so it finishes in about
  /// as long as the fix took.
  Future<void> retryFailed() async {
    if (_failedAssets.isEmpty) return;
    if (_busy) return;   // shares _failedAssets/_sent with a live run
    _busy = true;
    await _keepAwake(true);
    try {
      await _retryFailed();
    } finally {
      await _keepAwake(false);
      _busy = false;
    }
  }

  Future<void> _retryFailed() async {
    _stop = false;
    // Re-find the LAN route: a retry usually follows fixing exactly the thing that
    // broke the connection, and it should get the fast path too.
    await _resolveUploadRoute();
    final queue = List<AssetEntity>.from(_failedAssets);
    _failedAssets.clear();
    _problems.clear();
    _failReason.clear();
    _failDetail.clear();

    final total = queue.length;
    var ok = 0, bad = 0;
    void report() => _emit(BackupProgress(
          state: BackupState.running,
          total: total,
          done: ok,
          failed: bad,
          message: 'Trying $total photo${total == 1 ? '' : 's'} again…',
          inFlight: _inFlight.values.toList(growable: false),
        ));
    // The retry screen showed no per-photo progress at all, which is the
    // worst place to omit it: these are the ones that already failed once,
    // and a person watching a retry wants to see it actually trying.
    onFileStart = (_, _) => report();
    onFileProgress = (_, _) => report();
    onFileDone = report;
    report();

    for (var i = 0; i < queue.length; i += _concurrency) {
      if (_stop) break;
      final slice = queue.skip(i).take(_concurrency).toList();
      final results = await Future.wait(slice.map(_send));
      for (var k = 0; k < results.length; k++) {
        if (results[k] == _Sent.failed) {
          bad++;
          _failedAssets.add(slice[k]);
        } else {
          ok++;
        }
      }
      report();
    }
    _noteFailures();
    await _flush();

    _emit(BackupProgress(
      state: _stop
          ? BackupState.paused
          : (bad > 0 && ok == 0 ? BackupState.failed : BackupState.done),
      total: total,
      done: ok,
      failed: bad,
      reasons: Map.unmodifiable(_problems),
      retryable: _failedAssets.length,
      // Both totals survive onto the finished state, which is where
      // somebody actually compares them.
      libraryCount: _libraryCount,
      serverCount: _serverCount,
      message: _stop
          ? 'Stopped.'
          : bad == 0
              ? 'All $ok went through this time.'
              : '$ok went through, $bad still could not be sent.',
    ));
    unawaited(refreshTally());
  }

  /// Why failures failed, in the server's own terms, counted per cause.
  final Map<String, int> _problems = {};

  /// The photos that did not go, so they can be retried directly instead of
  /// walking the whole library again. A retry after fixing the cause — waking
  /// the computer, signing back in — should take seconds, not another full
  /// scan of twenty thousand photos.
  /// The last counts either side reported. Kept on the service rather than
  /// recomputed by the screen, because asking the photo library how big it is
  /// costs a platform call and the screen rebuilds on every progress tick.
  int? _libraryCount;
  int? _serverCount;

  /// Ask both sides how many they have, without running a backup.
  ///
  /// So the comparison is on screen BEFORE somebody presses the button, which
  /// is when they are looking at the phone wondering whether it worked, not
  /// after they have started another run to find out.
  Future<void> refreshCounts() async {
    try {
      final albums = await PhotoManager.getAssetPathList(
          onlyAll: true, type: RequestType.common);
      if (albums.isNotEmpty) _libraryCount = await albums.first.assetCountAsync;
    } catch (_) {
      // A phone that will not answer is not a reason to fail the screen.
    }
    _serverCount = await _serverItemCount();
    _emit(BackupProgress(
      state: progress.state,
      total: progress.total,
      done: progress.done,
      skipped: progress.skipped,
      failed: progress.failed,
      message: progress.message,
      reasons: progress.reasons,
      retryable: progress.retryable,
      libraryCount: _libraryCount,
      serverCount: _serverCount,
    ));
    unawaited(refreshTally());
  }

  /// What the person has told this backup to stop trying.
  ///
  /// Held in memory for the length of a run so the per-page filter is a set
  /// lookup, and re-read at the start of each run so a decision made on the
  /// failures card takes effect on the very next press rather than the next
  /// launch.
  Set<String> _ignored = const {};

  Future<void> _loadIgnored() async {
    final led = _ledger;
    if (led == null) return;
    try {
      _ignored = await led.ignoredForBackup();
    } catch (_) {
      // A list that cannot be read means nothing is skipped, which is the
      // safe direction: the worst case is that a file is offered again.
      _ignored = const {};
    }
  }

  /// Stop trying this one.
  ///
  /// For the file that will never go — a video the computer refuses, something
  /// the phone cannot read — where every run spends minutes on it, fails, and
  /// leaves the same red number on the screen. Nothing is deleted and nothing
  /// is claimed to be backed up: it is recorded as a decision, and it can be
  /// undone.
  Future<void> ignoreAsset(AssetEntity asset) async {
    final reason = _failReason[asset.id] ?? '';
    await _ledger?.ignoreForBackup(asset.id, reason: reason);
    _ignored = {..._ignored, asset.id};
    // Off the failures card at once. Leaving it there until the next run would
    // make the button look as though it had not worked.
    _failedAssets.removeWhere((a) => a.id == asset.id);
    _failReason.remove(asset.id);
    _emit(BackupProgress(
      state: progress.state,
      total: progress.total,
      done: progress.done,
      skipped: progress.skipped,
      failed: progress.failed > 0 ? progress.failed - 1 : 0,
      message: progress.message,
      reasons: progress.reasons,
      retryable: _failedAssets.length,
      libraryCount: _libraryCount,
      serverCount: _serverCount,
    ));
  }

  /// Try it again after all. The asset is not in the ledger — it was never
  /// sent — so the next run picks it up exactly as it would have before.
  Future<void> unignoreAsset(String assetId) async {
    await _ledger?.unignoreForBackup(assetId);
    _ignored = {..._ignored}..remove(assetId);
    _emit(progress);
  }

  /// The skipped list, with what each one was stuck on.
  Future<List<({String id, String reason})>> ignoredItems() async =>
      await _ledger?.ignoredWithReasons() ?? const [];

  // ------------------------------------------- deleted on the computer

  /// Sent once and since deleted on the computer, awaiting an answer.
  List<String> get heldDeleted => List.unmodifiable(_held);

  /// Check that what this phone sent is still on the computer, by the hash it
  /// was sent with. Run when the computer's count has DROPPED.
  ///
  /// This used to forget the whole "already sent" list and let the next run
  /// re-send whatever was missing. An upload of a binned photo takes it back
  /// out of the Bin, so that quietly undid deletions made on purpose. Now
  /// whatever is missing is HELD, and the Backup screen asks.
  ///
  /// Items sent before hashes were remembered have nothing to compare, so
  /// they are offered again as before; the run hashes each one and still
  /// holds any the computer has in its Bin. Returns false if the computer
  /// could not be asked, so the caller keeps the drop for the next run.
  Future<bool> _checkComputerStillHas() async {
    final led = _ledger;
    if (led == null) {
      _sent.clear();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_sentKey);
      return true;
    }
    final List<({String id, String? hash})> rows;
    try {
      rows = await led.ledgerHashes();
    } catch (_) {
      return false;
    }
    final byHash = <String, List<String>>{};
    final unhashed = <String>[];
    for (final r in rows) {
      if (_held.contains(r.id)) continue;
      final h = r.hash;
      if (h == null || h.isEmpty) {
        unhashed.add(r.id);
      } else {
        (byHash[h] ??= []).add(r.id);
      }
    }
    final hashes = byHash.keys.toList();
    final missing = <String>[];
    for (var i = 0; i < hashes.length; i += 1000) {
      final part = hashes.sublist(i, i + 1000 > hashes.length ? hashes.length : i + 1000);
      try {
        final r = await _net.post('/api/gallery/have', {'hashes': part});
        final have = {
          for (final h in ((r is Map ? r['have'] as List? : null) ?? const []))
            '$h'
        };
        for (final h in part) {
          if (!have.contains(h)) missing.addAll(byHash[h]!);
        }
      } catch (_) {
        return false;
      }
    }
    if (unhashed.isNotEmpty) {
      try {
        await led.forgetBackedUp(unhashed);
      } catch (_) {
        return false;
      }
      _sent.removeAll(unhashed);
    }
    _held.addAll(missing);
    await _flush();
    return true;
  }

  /// "Send again": back to the computer (a binned copy comes out of its Bin).
  Future<void> sendAgain(Iterable<String> ids) async {
    if (_busy) return;
    final list = ids.toList();
    if (list.isEmpty) return;
    try {
      await _ledger?.forgetBackedUp(list);
    } catch (_) {/* the upload below re-records whatever goes */}
    _sent.removeAll(list);
    _held.removeAll(list);
    await _flush();
    for (final id in list) {
      if (_failedAssets.any((f) => f.id == id)) continue;
      final a = await AssetEntity.fromId(id);
      if (a != null) _failedAssets.add(a);
    }
    await retryFailed();
  }

  /// "Keep deleted": never offered again, filed in the skipped list (where it
  /// can still be undone).
  Future<void> keepDeleted(Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    for (final id in list) {
      try {
        await _ledger?.ignoreForBackup(id, reason: deletedOnComputerReason);
      } catch (_) {}
    }
    try {
      await _ledger?.forgetBackedUp(list);
    } catch (_) {}
    _sent.removeAll(list);
    _held.removeAll(list);
    _ignored = {..._ignored, ...list};
    await _flush();
    _emit(progress);
    unawaited(refreshTally());
  }

  // ---------------------------------------------- what stands where

  /// Why this item last failed, if it did.
  String problemFor(String id) => _failReason[id] ?? _savedFail[id] ?? '';

  /// Where each of these items stands. For SHOWING state only: an item edited
  /// since it was sent still reads as backed up until the next run sees it.
  Future<Map<String, AssetBackupState>> statesFor(List<String> ids) async {
    final led = _ledger;
    Set<String> backed;
    try {
      backed = led == null
          ? _sent.intersection(ids.toSet())
          : await led.backedUpAmong(ids);
    } catch (_) {
      backed = const {};
    }
    return {
      for (final id in ids)
        id: _held.contains(id)
            ? AssetBackupState.deletedOnComputer
            : _ignored.contains(id)
                ? AssetBackupState.skipped
                : (backed.contains(id) || _sent.contains(id))
                    ? AssetBackupState.backedUp
                    : (_savedFail.containsKey(id) || _failReason.containsKey(id))
                        ? AssetBackupState.problem
                        : AssetBackupState.waiting,
    };
  }

  BackupTally? _tally;

  /// The last full count, or null before the first.
  BackupTally? get tally => _tally;
  bool _tallying = false;

  /// Count both libraries, photos and videos apart, and sort everything not
  /// on the computer by why. Reads the library index and the ledger only; no
  /// file is opened, so it is quick even on a large library.
  Future<BackupTally?> refreshTally() async {
    if (_tallying) return _tally;
    _tallying = true;
    try {
      // Not while a run owns these lists: load() re-reads them from disk.
      if (!_busy) await load();
      await _loadIgnored();
      final albums = await PhotoManager.getAssetPathList(
          onlyAll: true, type: RequestType.common);
      var photos = 0, videos = 0;
      final waiting = <String>[], problem = <String>[], deleted = <String>[],
          skipped = <String>[];
      if (albums.isNotEmpty) {
        final all = albums.first;
        final count = await all.assetCountAsync;
        _libraryCount = count;
        const page = 500;
        for (var offset = 0; offset < count; offset += page) {
          final batch =
              await all.getAssetListRange(start: offset, end: offset + page);
          if (batch.isEmpty) break;
          for (final a in batch) {
            if (a.type == AssetType.video) {
              videos++;
            } else {
              photos++;
            }
          }
          final states = await statesFor([for (final a in batch) a.id]);
          states.forEach((id, s) {
            switch (s) {
              case AssetBackupState.waiting:
                waiting.add(id);
              case AssetBackupState.problem:
                problem.add(id);
              case AssetBackupState.deletedOnComputer:
                deleted.add(id);
              case AssetBackupState.skipped:
                skipped.add(id);
              case AssetBackupState.backedUp:
                break;
            }
          });
        }
      }
      final computer = await _computerCounts();
      _tally = BackupTally(
        phonePhotos: photos,
        phoneVideos: videos,
        computerPhotos: computer?.photos,
        computerVideos: computer?.videos,
        waiting: waiting,
        problem: problem,
        deleted: deleted,
        skipped: skipped,
      );
      notifyListeners();
      return _tally;
    } catch (_) {
      // A tally that cannot be made leaves the last one on screen.
      return _tally;
    } finally {
      _tallying = false;
    }
  }

  /// The computer's photos and videos, apart. Archived ones count: archiving
  /// hides a photo, it does not un-back it up. Falls back to the gallery's own
  /// totals on a computer too old to have the counts route.
  Future<({int photos, int videos})?> _computerCounts() async {
    int? n(Object? v) => v is num ? v.toInt() : int.tryParse('$v');
    try {
      final r = await _api.get('/api/gallery/backup/counts');
      if (r is Map && n(r['photos']) != null && n(r['videos']) != null) {
        return (photos: n(r['photos'])!, videos: n(r['videos'])!);
      }
    } catch (_) {}
    try {
      final p = await _api.get('/api/gallery', {'kind': 'photo', 'limit': '1'});
      final v = await _api.get('/api/gallery', {'kind': 'video', 'limit': '1'});
      final pt = p is Map ? n(p['total']) : null;
      final vt = v is Map ? n(v['total']) : null;
      if (pt != null && vt != null) return (photos: pt, videos: vt);
    } catch (_) {}
    return null;
  }

  /// Every reason from this run, written down so the list survives a restart.
  void _noteFailures() {
    for (final a in _failedAssets) {
      _savedFail[a.id] = _failReason[a.id] ?? 'could not be sent.';
    }
  }

  Future<bool> _onWifi() async {
    try {
      final c = await Connectivity().checkConnectivity();
      return c.contains(ConnectivityResult.wifi) ||
          c.contains(ConnectivityResult.ethernet);
    } catch (_) {
      return false;
    }
  }

  final List<AssetEntity> _failedAssets = [];

  /// The reason each failed asset did not go, keyed by asset id. `_problems`
  /// counts causes for the summary; this ties one cause to one photo so the
  /// screen can show the person WHICH files are stuck, not merely how many.
  final Map<String, String> _failReason = {};

  /// The actual photos that did not go, newest struggle first, so the screen can
  /// show them as thumbnails. Unmodifiable — the list is owned by the run.
  List<AssetEntity> get failedAssets => List.unmodifiable(_failedAssets);

  /// Why this specific photo did not go, in the server's own terms; '' if it
  /// was not one of the failures.
  String reasonFor(String assetId) => _failReason[assetId] ?? '';

  void _blame(AssetEntity asset, String reason) {
    _problems[reason] = (_problems[reason] ?? 0) + 1;
    _failReason[asset.id] = reason;
  }

  /// Tell the COMPUTER what this phone could not send.
  ///
  /// The server's refusal log has answered every upload question so far, and
  /// it has one blind spot that is structural rather than an oversight: it
  /// can only see requests that arrive. Everything `_blame` records here
  /// happens BEFORE a request — a video still in iCloud, a file that will not
  /// open, a read that throws — so the server sees nothing and the log stays
  /// empty.
  ///
  /// That is precisely how two videos went missing today. The log had not one
  /// line about any video, which reads as "nothing was tried" and is the
  /// opposite of what was happening. The phone knew the reason for both the
  /// whole time and had no way to say it.
  ///
  /// One request at the end of the run, not one per failure: a phone that has
  /// just failed to upload forty photos should not then make forty more
  /// requests to complain about it.
  Future<void> _reportFailures() async {
    if (_failedAssets.isEmpty) return;
    try {
      final entries = [
        for (final a in _failedAssets.take(100))
          {
            // The id when there is no name: an empty name is what this log
            // showed for the video that failed ten times, which made the
            // entries impossible to tell apart.
            'name': (a.title ?? '').isEmpty ? a.id : a.title,
            'video': a.type == AssetType.video,
            'bytes': _lastKnownSize[a.id] ?? 0,
            'reason': _failReason[a.id] ?? 'no reason recorded',
            'detail': _failDetail[a.id] ?? '',
          }
      ];
      await _net.post('/api/gallery/backup/report', entries);
    } catch (_) {
      // Never let the diagnostic break the run it is describing. A backup
      // that fails because it could not file a complaint would be a worse
      // bug than the one this exists to find.
    }
  }

  /// How big each item was, for the report. Recorded as the upload starts,
  /// because by the time it fails the file may be exactly what could not be
  /// read — asking its length again is asking the question that failed.
  final Map<String, int> _lastKnownSize = {};

  /// The causes, worst first, as sentences a person can act on.
  List<String> get problemLines {
    final e = _problems.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final x in e) '${x.value} photo${x.value == 1 ? '' : 's'}: ${x.key}'];
  }

  /// The file for one asset, FETCHING IT BACK FROM iCLOUD if that is where
  /// it lives.
  ///
  /// This is why "so many photos are not sending" on an iPhone. With
  /// Optimise Storage on — which is the default once a phone fills up — most
  /// of the camera roll is not on the phone at all; the full-size original
  /// sits in iCloud and only a small preview is local. `originFile` does not
  /// bring one back: it returns null, and every one of those photos was being
  /// reported as a failure that no amount of retrying could fix.
  ///
  /// `loadFile` with a progress handler is the API that asks Apple to send
  /// the original down. It can take a while on a big video, which is exactly
  /// why the progress is reported rather than swallowed — otherwise the
  /// backup looks frozen on the photo it is quietly downloading.
  ///
  /// Android never takes this path: `isLocallyAvailable` is always true
  /// there, and `originFile` has always worked.
  Future<AssetFileResult> _fileFor(AssetEntity asset) async {
    PMProgressHandler? handler;
    StreamSubscription<PMProgressState>? sub;
    if (Platform.isIOS || Platform.isMacOS) {
      handler = PMProgressHandler();
      sub = handler.stream.listen((e) {
        // Shown as its own state, because "downloading from iCloud" and
        // "uploading to your computer" are different waits and telling
        // somebody the wrong one is worse than telling them nothing.
        _itemFetching(asset.id, e.progress);
        onFileProgress?.call(0, 0);
      });
    }
    try {
      // Every route iOS offers, and the REAL reason when none works — see
      // asset_file.dart for the video that was blamed on iCloud ten times
      // on a phone with iCloud switched off.
      return await obtainAssetFile(asset, progress: handler);
    } finally {
      await sub?.cancel();
    }
  }

  /// What the platform said about each failed item, for the computer's log.
  final Map<String, String> _failDetail = {};

  /// What became of one photo. `bool` could not tell "stored" from "the server
  /// already had it", and the difference is the whole of the count mismatch.
  Future<_Sent> _send(AssetEntity asset) async {
    try {
      // originFile, not file: `file` hands back a transcoded copy on iOS, which
      // is slower and loses the original. The server decodes HEIC itself.
      _beginFetch(asset);
      final got = await _fileFor(asset);
      final f = got.file;
      if (f == null) {
        _failDetail[asset.id] = got.detail;
        _blame(asset, got.reason);
        return _Sent.failed;
      }
      // THE SIZE FIRST, AND THE BYTES ONLY IF THEY ARE SAFE TO HOLD.
      //
      // This used to read every file whole before deciding anything, so a
      // two-gigabyte recording asked the phone for two gigabytes of memory
      // and was killed for it — which is what "some videos not moving,
      // showing error" was. A big file is now streamed off the disk a piece
      // at a time and never exists in memory at once.
      final int fileSize;
      try {
        fileSize = await f.length();
      } catch (_) {
        _blame(asset, 'could not be read from this phone.');
        return _Sent.failed;
      }
      if (fileSize <= 0) {
        _blame(asset, 'could not be read from this phone.');
        return _Sent.failed;
      }

      // Send the real duration: the computer reads it off the video with OpenCV,
      // which is unreliable on iPhone HEVC and left every clip showing "0:01".
      // `asset.duration` is seconds (0 for a photo).
      // Large files go up in resumable pieces so a break does not send them
      // again from nothing; photos keep the one-shot path, which has been
      // driven hard and works.
      final label = asset.title ?? '${asset.id}.jpg';
      final ms = asset.duration > 0 ? asset.duration * 1000 : 0;
      _lastKnownSize[asset.id] = fileSize;
      _beginItem(asset, label, fileSize);
      onFileStart?.call(label, fileSize);
      String? streamedDigest;
      final ({int status, Map<String, dynamic> body}) r;
      // EVERY VIDEO GOES UP IN PIECES, whatever it weighs.
      //
      // The threshold used to be size alone, so a short clip under 16 MB took
      // the one-shot path — and that path decides photo-or-video from the
      // magic bytes and the FILENAME, which this phone frequently sends empty.
      // Guessed wrong, a clip got the 30 MB photo limit. The server's refusal
      // log is full of exactly that: sixteen ordinary clips, every one refused
      // at 28 MB, none of which could ever have arrived.
      //
      // The chunked path carries `duration_ms` on every request, and a
      // duration is something no photograph has — so a video is never left to
      // be inferred from a name that is not there. It also resumes, which a
      // clip of any size benefits from on a home connection.
      final isVideo = asset.type == AssetType.video;
      if (isVideo || fileSize >= _resumeFrom) {
        final got = await _uploadResumableFile(f, fileSize, label, asset.id,
            durationMs: ms);
        r = got.result;
        streamedDigest = got.digest;
      } else {
        final bytes = await f.readAsBytes();
        if (bytes.isEmpty) {
          _blame(asset, 'could not be read from this phone.');
          return _Sent.failed;
        }
        // A photo goes in one request, so there is no progress to report
        // between nothing and everything. It still appears in the row for as
        // long as it takes, which on a home connection is a second or two —
        // and four of them at once is what the row exists to show.
        _itemProgress(asset.id, 0, bytes.length);
        onFileProgress?.call(0, bytes.length);
        r = await _upload(bytes, label, durationMs: ms);
        // ONLY on success. This marked every photo 100% the moment the
        // request returned, success or not — so a photo that never reached
        // the computer filled its bar and then appeared under "not sent",
        // which is the most confusing thing a progress bar can do: it says
        // the work is done and then says it failed.
        if (r.status >= 200 && r.status < 300) {
          _itemProgress(asset.id, bytes.length, bytes.length);
          onFileProgress?.call(bytes.length, bytes.length);
        }
        streamedDigest = sha256.convert(bytes).toString();
      }
      if (r.status >= 200 && r.status < 300) {
        _rememberAsset(asset);
        // A video's poster comes from the phone, which decodes HEVC where the
        // computer's OpenCV cannot — without it every iPhone clip showed the
        // neutral "black" tile. Best effort, keyed by the same hash the server
        // stores, and skipped for photos (they poster themselves).
        if (asset.type == AssetType.video) {
          // The digest was computed WHILE the file went up, chunk by chunk —
          // re-reading a two-gigabyte clip only to hash it would undo the
          // whole point of streaming it.
          await _sendPoster(asset, streamedDigest ?? '');
        }
        // The server answers 200 for a photo it already holds, saying so in
        // the body. Counted as new, that is a backup claiming to have sent
        // thousands while the gallery gains none — which is exactly what a
        // reinstall looked like, because the phone's "already sent" memory is
        // local and starts empty.
        return r.body['duplicate'] == true ? _Sent.already : _Sent.stored;
      }
      // Naming the cause is the entire difference between a person fixing this
      // in ten seconds and reporting "backup does not work".
      _blame(asset, switch (r.status) {
        0 => 'your computer could not be reached. Check it is awake and that '
            'the address in Profile is right.',
        // A TIMEOUT IS NOT UNREACHABLE. Both used to arrive here as 0, so a
        // large video that simply needed longer was reported as a computer
        // that was asleep -- and somebody spent their time checking a machine
        // that had been awake throughout. Videos are almost always what this
        // is, so the advice names the thing that actually helps.
        kTimedOut => 'it took too long to send. Large videos need a fast '
            'connection - try again on the same wifi as your computer.',
        401 => 'your session has expired. Sign out and back in.',
        402 => 'the licence on your computer needs attention — photos cannot '
            'be added until it does.',
        403 => 'this account is not allowed to add photos.',
        413 => 'they are larger than your computer will accept.',
        >= 500 => 'your computer answered with an error (${r.status}). Its own '
            'console may say more.',
        _ => 'your computer refused the upload (${r.status}).',
      });
      return _Sent.failed;
    } catch (_) {
      _blame(asset, 'could not be read from this phone.');
      return _Sent.failed;
    } finally {
      // Whatever became of it, it is no longer in the air. In a `finally`
      // rather than before each return: there are eight ways out of this
      // method and a failed upload left sitting at 40% reads as stuck for
      // the rest of the run.
      _endItem(asset.id);
      onFileDone?.call();
    }
  }

  /// Returns the HTTP status: 2xx is a success, 0 means it never arrived.
  Future<({int status, Map<String, dynamic> body})> _upload(
      Uint8List bytes, String name, {int durationMs = 0}) async {
    // Multipart by hand rather than pulling in a client: one field, one file, and
    // the server's /api/gallery/upload has been driven with exactly this shape.
    final boundary = '----safenest${DateTime.now().microsecondsSinceEpoch}';

    // A filename is a header VALUE. A quote, a newline or a stray CR in a photo
    // title would break the Content-Disposition line and, with a newline, let
    // the name inject headers of its own. Phone camera names are tame; names
    // that came off a computer, a messaging app or a rename are not.
    final safe = name
        .replaceAll(RegExp(r'[\r\n"\\]'), '_')
        .replaceAll(RegExp(r'[\x00-\x1f]'), '_');

    final head = utf8.encode('--$boundary\r\n'
        'Content-Disposition: form-data; name="file"; filename="$safe"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n');
    final tail = utf8.encode('\r\n--$boundary--\r\n');

    // A BytesBuilder, not `<int>[...head, ...bytes, ...tail]`.
    //
    // That spread built a growable List<int> of BOXED integers — for a 4 MB
    // photo, four million heap objects instead of a four-megabyte buffer, and
    // four of those alive at once because uploads run four at a time. On a
    // phone backing up a large library that is an out-of-memory kill, and the
    // library most worth backing up is the biggest one.
    final buf = BytesBuilder(copy: false)
      ..add(head)
      ..add(bytes)
      ..add(tail);

    try {
      return await _postUploadRaw(
        '/api/gallery/upload?faces=0${durationMs > 0 ? '&duration_ms=$durationMs' : ''}',
        buf.takeBytes(),
        'multipart/form-data; boundary=$boundary',
      );
    } catch (_) {
      return (status: 0, body: const <String, dynamic>{});
    }
  }

  /// Anything at least this big goes up in pieces that can be resumed.
  ///
  /// Photos do not need it: a few megabytes either arrives or does not, and
  /// the one-shot path above has been driven hard and works. Videos are the
  /// whole problem -- a 300 MB clip that died at 280 MB used to start again
  /// from nothing, which on a home upstream measured at 0.76 MB/s means it
  /// never finishes however many times it is retried.
  static const _resumeFrom = 16 * 1024 * 1024;

  /// How much goes in one request, and therefore how much is in memory at
  /// once. Small enough that a phone never feels it; large enough that a
  /// gigabyte is 256 requests rather than thousands.
  static const _chunkBytes = 4 * 1024 * 1024;

  /// Send a large file in pieces, continuing from whatever the computer holds.
  ///
  /// The upload id comes from the ASSET, not from this attempt. A fresh id
  /// each time would orphan the half-sent copy on the computer and start again
  /// from zero -- the very thing this exists to stop.
  /// Called as each file starts and as it progresses, so a screen can show
  /// WHICH photo is going up and how far through it is.
  void Function(String label, int totalBytes)? onFileStart;
  void Function(int sent, int total)? onFileProgress;

  /// Fired when an item finishes, fails or is abandoned, so the screen drops
  /// it from the row. Without it a failed upload would sit there at 40% for
  /// the rest of the run, which reads as stuck rather than finished.
  void Function()? onFileDone;

  String _fileLabel = '';
  int _fileSent = 0;
  int _fileTotal = 0;

  /// In flight, keyed by asset id. A LinkedHashMap by construction, so the
  /// order is the order they started — which keeps the row on screen stable
  /// instead of reshuffling every time one reports progress.
  final Map<String, BackupItem> _inFlight = {};

  void _beginItem(AssetEntity asset, String label, int bytes) {
    _inFlight[asset.id] = BackupItem(
      id: asset.id,
      label: label,
      isVideo: asset.type == AssetType.video,
      total: bytes,
    );
  }

  void _itemProgress(String assetId, int sent, int total) {
    final had = _inFlight[assetId];
    if (had != null) _inFlight[assetId] = had.withProgress(sent, total);
  }

  void _endItem(String assetId) => _inFlight.remove(assetId);

  /// An item that is being fetched back from iCloud before it can be sent.
  void _beginFetch(AssetEntity asset) {
    _inFlight[asset.id] = BackupItem(
      id: asset.id,
      label: asset.title ?? asset.id,
      isVideo: asset.type == AssetType.video,
      fetching: true,
    );
  }

  void _itemFetching(String assetId, double progress) {
    final had = _inFlight[assetId];
    if (had != null) _inFlight[assetId] = had.withFetch(progress);
  }

  /// Send one large file WITHOUT ever holding it in memory.
  ///
  /// The resumable path already existed, and it still took a `Uint8List` —
  /// so the caller had to read the whole file first and a long 4K recording
  /// asked the phone for gigabytes it was not going to get. The phone killed
  /// the app or the read simply failed, and the backup screen showed an error
  /// against a file that was perfectly fine.
  ///
  /// Here the file is opened once and read a chunk at a time, straight into
  /// the request. Memory is one chunk, whatever the clip weighs.
  ///
  /// The sha256 is accumulated over the same chunks on the way past. The
  /// poster upload needs that digest, and re-reading two gigabytes to
  /// calculate it afterwards would give back everything this saves.
  Future<({({int status, Map<String, dynamic> body}) result, String? digest})>
      _uploadResumableFile(File file, int total, String name, String assetId,
          {int durationMs = 0}) async {
    final id = 'a${assetId.replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}';
    final safe = name
        .replaceAll(RegExp(r'[\r\n"\\]'), '_')
        .replaceAll(RegExp(r'[\x00-\x1f]'), '_');
    final q = 'upload_id=$id&filename=$safe'
        '${durationMs > 0 ? '&duration_ms=$durationMs' : ''}';

    var sent = 0;
    try {
      final st = await _net.get('/api/gallery/upload/status?upload_id=$id');
      final have = (st is Map ? (st['received'] as num?)?.toInt() : null) ?? 0;
      if (have > 0 && have < total) {
        sent = have;
      } else if (have >= total) {
        await _net.post('/api/gallery/upload/abandon?upload_id=$id', null);
      }
    } catch (_) {
      // An older computer has no status route. Reading the whole file is the
      // only way to talk to it, and for a file this size that may fail — but
      // failing here is better than not trying, and the honest error names
      // the real cause.
      try {
        final bytes = await file.readAsBytes();
        final r = await _upload(bytes, name, durationMs: durationMs);
        return (result: r, digest: sha256.convert(bytes).toString());
      } catch (_) {
        return (
          result: (status: 0, body: const <String, dynamic>{}),
          digest: null
        );
      }
    }

    // RESUMING MEANS THE DIGEST CANNOT BE COMPLETED. The bytes already on the
    // computer went past in an earlier run and cannot be hashed now without
    // re-reading them, so the poster is skipped for a resumed clip rather
    // than being sent under a hash that does not match. It is a still frame;
    // the video itself is what matters.
    var resumed = sent > 0;
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);

    final handle = await file.open();
    try {
      if (resumed) await handle.setPosition(sent);
      _itemProgress(assetId, sent, total);
      onFileProgress?.call(sent, total);
      while (sent < total) {
        if (_stop) {
          return (
            result: (status: 0, body: const <String, dynamic>{}),
            digest: null
          );
        }
        final want = (sent + _chunkBytes) > total ? total - sent : _chunkBytes;
        final piece = await handle.read(want);
        if (piece.isEmpty) break;
        final last = sent + piece.length >= total;

        // ONE CHUNK, WITH PATIENCE.
        //
        // This used to give up on the whole file the moment any request came
        // back non-200. For a photo that is right — there is one request, and
        // it either worked or it did not. For a two-gigabyte video over a home
        // connection it is close to guaranteed failure: that is five hundred
        // requests, and the chance of all five hundred surviving a domestic
        // wifi link is not good. One dropped packet threw away everything
        // already sent for that run.
        //
        // Transient causes are retried with a growing pause; a real refusal —
        // the computer saying no — is not, because repeating it would only
        // waste the connection and hide the reason.
        var attempt = 0;
        ({int status, Map<String, dynamic> body}) r;
        while (true) {
          r = await _postUploadRaw(
            '/api/gallery/upload/chunk?$q&offset=$sent&total=${last ? total : 0}',
            piece,
            'application/octet-stream',
          );
          if (r.status == 200) break;

          if (r.status == 409) {
            // The computer holds a different amount than we believed. Ask it
            // rather than guessing.
            final st =
                await _net.get('/api/gallery/upload/status?upload_id=$id');
            final have =
                (st is Map ? (st['received'] as num?)?.toInt() : null) ?? 0;
            if (have == sent) return (result: r, digest: null);
            sent = have;
            await handle.setPosition(sent);
            // THE HASH IS NOW WRONG AND MUST NOT BE SENT. Bytes were skipped
            // or re-covered, so what this hasher holds no longer describes the
            // file. It went unnoticed because the poster it keys is a still
            // frame: the wrong digest simply meant the still was filed against
            // nothing, and the video looked fine.
            resumed = true;
            _itemProgress(assetId, sent, total);
            onFileProgress?.call(sent, total);
            break;
          }

          if (!_worthRetrying(r.status) || attempt >= _chunkAttempts) {
            return (result: r, digest: null);
          }
          attempt++;
          // 1s, 2s, 4s, 8s. Long enough for a wifi handover or a computer
          // waking up, short enough that a real outage is reported rather
          // than sat through.
          await Future<void>.delayed(Duration(seconds: 1 << (attempt - 1)));
          if (_stop) {
            return (
              result: (status: 0, body: const <String, dynamic>{}),
              digest: null
            );
          }
          // Resending the SAME chunk is safe: the computer checks the offset
          // and answers 409 if this one already landed, which the branch above
          // then reconciles. That is the case where a chunk arrived and only
          // the reply was lost, which is the commonest way a mobile upload
          // fails.
        }
        if (r.status != 200) continue;   // a 409 re-sync; read from the new offset

        if (!resumed) hasher.add(piece);
        sent += piece.length;
        _itemProgress(assetId, sent, total);
        onFileProgress?.call(sent, total);
        if (last) {
          hasher.close();
          return (
            result: r,
            digest: resumed ? null : digestSink.value?.toString()
          );
        }
      }
    } finally {
      await handle.close();
    }
    return (result: (status: 0, body: const <String, dynamic>{}), digest: null);
  }

  /// Is this worth sending again, or is it the computer saying no?
  ///
  /// 0 is this app's own "the request never completed" — no network, a dropped
  /// connection, a timeout — and is the single commonest failure on a phone.
  /// 5xx is the computer having a bad moment. 408 and 429 ask in so many words
  /// to try again.
  ///
  /// Everything else is a decision: 413 too large, 401 signed out, 400 the
  /// file is not what it claims. Repeating those spends the connection to be
  /// told the same thing, and buries the reason under a delay.
  static bool _worthRetrying(int status) {
    // 507 is "your computer is full". It is a 5xx, and it is the one 5xx that
    // will certainly still be true in eight seconds — retrying it wastes the
    // connection and, worse, delays the only message that tells somebody what
    // to go and do about it.
    if (status == 507) return false;
    return status == 0 || status == 408 || status == 429 || status >= 500;
  }

  /// How many times one chunk is re-sent before the file is reported stuck.
  static const _chunkAttempts = 4;

  /// The retry rule, exposed so it can be tested as a rule rather than only
  /// exercised through a two-gigabyte upload.
  @visibleForTesting
  static bool worthRetryingStatus(int status) => _worthRetrying(status);

  @visibleForTesting
  static int get chunkAttempts => _chunkAttempts;
}
