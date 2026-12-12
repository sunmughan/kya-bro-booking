// Campaigns, chat and UPI payment screens for the public app.
//
// Every control performs its real action against Firestore:
// - filter chips filter the list; New booking opens Browse;
// - campaign detail shows the timeline, deliverables and rating from the
//   real campaign document; rating writes once, after delivery;
// - chat sends and receives real messages; the thread is marked seen on
//   open, which is what clears the other side's unread state;
// - UPI payment builds a real upi://pay URI from the creator's UPI ID,
//   draws a real QR from it, opens the UPI app, and shows the true
//   payment state (initiated / returned / awaiting creator confirmation /
//   paid / failed). It never shows a success the backend did not confirm.

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'marketplace.dart';
import 'marketplace_models.dart';
import 'marketplace_service.dart';
import 'marketplace_theme.dart';
import 'animations.dart';
import 'upi_service.dart';
import 'firestore_service.dart';

// ---------------- Campaigns list ----------------

class CampaignsPage extends StatefulWidget {
  const CampaignsPage({super.key});
  @override
  State<CampaignsPage> createState() => _CampaignsPageState();
}

class _CampaignsPageState extends State<CampaignsPage> {
  String _filter = 'All'; // All | Active | Delivered | Delayed
  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return const Center(
          child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Sign in to see your campaigns.')));
    }
    return StreamBuilder<List<Campaign>>(
      stream: MarketplaceService.campaignsForUserStream(uid),
      builder: (c, s) {
        final now = DateTime.now();
        final all = s.data ?? [];
        final filtered = all.where((cp) {
          final st = cp.effectiveStatus(now);
          if (_filter == 'Active') {
            return st != 'delivered';
          }
          if (_filter == 'Delivered') return st == 'delivered';
          if (_filter == 'Delayed') return st == 'delayed';
          return true;
        }).toList();
        return ListView(padding: const EdgeInsets.all(16), children: [
          Row(children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('My campaigns',
                      style:
                          TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  Text('All your creator projects',
                      style: TextStyle(color: MarketplaceTheme.muted)),
                ],
              ),
            ),
            FilledButton(
              onPressed: () => MarketplaceNavigation.openBrowse?.call(context),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text('New booking', softWrap: false),
            ),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: ['All', 'Active', 'Delivered', 'Delayed']
              .map((f) => ChoiceChip(
                    label: Text(f, softWrap: false),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ))
              .toList()),
          const SizedBox(height: 12),
          if (all.isEmpty)
            const EmptyState(
              title: 'No campaigns yet',
              body:
                  'Book a creator and the project appears here with its status, timeline and chat.',
            )
          else if (filtered.isEmpty)
            const EmptyState(
              title: 'Nothing in this filter',
              body: 'Try another filter.',
            )
          else
            ...filtered.asMap().entries.map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: FadeSlideIn(
                    delayMs: e.key * 70,
                    child: _CampaignCard(campaign: e.value, now: now),
                  ),
                )),
        ]);
      },
    );
  }
}

class _CampaignCard extends StatelessWidget {
  final Campaign campaign;
  final DateTime now;
  const _CampaignCard({required this.campaign, required this.now});
  @override
  Widget build(BuildContext context) {
    final st = campaign.effectiveStatus(now);
    final delayed = st == 'delayed';
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: delayed
                ? MarketplaceTheme.selectedBorder
                : MarketplaceTheme.border),
      ),
      child: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => CampaignDetailPage(campaignId: campaign.id))),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                  child: Text(campaign.title,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
                MPBadge(campaignStatusLabel(st), amber: delayed),
              ]),
              const SizedBox(height: 4),
              Text(
                  '${campaign.creatorName} · ${campaign.type}${campaign.durationSeconds != null ? ' ${campaign.durationSeconds}s' : ''}${campaign.storyCount != null ? ' · ${campaign.storyCount} stories' : ''} · Due ${shortDate(campaign.deliveryDue)}',
                  style: const TextStyle(color: MarketplaceTheme.muted)),
              Text(
                  'Booking ${campaign.bookingId} · ${campaign.paymentStatus == 'paid' ? '${inr(campaign.totalPrice)} paid' : inr(campaign.totalPrice)}',
                  style: const TextStyle(color: MarketplaceTheme.muted)),
              if (delayed && campaign.delayNote != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('Creator updated: ${campaign.delayNote!}',
                      style: const TextStyle(
                          color: MarketplaceTheme.amber, fontSize: 13)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------- Campaign detail ----------------

class CampaignDetailPage extends StatelessWidget {
  final String campaignId;
  const CampaignDetailPage({super.key, required this.campaignId});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Campaign detail')),
      body: StreamBuilder<Campaign?>(
        stream: MarketplaceService.campaignStream(campaignId),
        builder: (c, s) {
          final cp = s.data;
          if (cp == null) {
            return const EmptyState(
              title: 'Campaign not found',
              body: 'This campaign may have been removed.',
            );
          }
          final now = DateTime.now();
          final st = cp.effectiveStatus(now);
          final delayed = st == 'delayed';
          // The creator never messages themselves from the client view;
          // the client starts the chat (see chat initiation rule).
          final viewerUid = FirebaseAuth.instance.currentUser?.uid;
          return FadeSlideIn(
            child: ListView(padding: const EdgeInsets.all(16), children: [
            Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(cp.title,
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    Text('${cp.creatorName} · Booking ${cp.bookingId}',
                        style: const TextStyle(
                            color: MarketplaceTheme.muted)),
                  ],
                ),
              ),
              MPBadge(campaignStatusLabel(st), amber: delayed),
            ]),
            if (delayed) ...[
              const SizedBox(height: 12),
              Card(
                color: MarketplaceTheme.card2,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Delay alert',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: MarketplaceTheme.amber)),
                      Text(
                          'Was due ${shortDate(cp.deliveryDue)}.${cp.delayNote != null ? ' Creator updated: ${cp.delayNote}' : ' The creator has not posted a new date yet.'}'),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Text('Timeline',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            _TimelineItem(
              done: true,
              title: 'Booking confirmed',
              subtitle: cp.createdAt == null
                  ? 'Payment: ${cp.paymentStatus}'
                  : '${shortDate(cp.createdAt)} · Payment: ${cp.paymentStatus}',
            ),
            _TimelineItem(
              done: cp.acceptedAt != null || cp.status != 'new',
              title: 'Creator accepted the brief',
              subtitle: cp.acceptedAt == null
                  ? (cp.status == 'new'
                      ? 'Waiting for the creator to accept'
                      : null)
                  : shortDate(cp.acceptedAt),
            ),
            _TimelineItem(
              done: cp.isDelivered,
              title: 'Shoot and draft video',
              subtitle: cp.isDelivered
                  ? 'Done'
                  : 'Expected ${shortDate(cp.deliveryDue)}',
            ),
            _TimelineItem(
              done: cp.isDelivered,
              title: 'Final delivery and post',
              subtitle: cp.isDelivered
                  ? 'Delivered ${shortDate(cp.deliveredAt)}'
                  : 'Expected ${shortDate(cp.deliveryDue)}',
            ),
            const SizedBox(height: 16),
            const Text('Deliverables',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (cp.deliverables.isEmpty)
              const Card(
                child: ListTile(
                  title: Text('No deliverables listed'),
                  subtitle: Text(
                      'The creator adds checklist items from the admin app.'),
                ),
              )
            else
              ...cp.deliverables.asMap().entries.map((e) => Card(
                    child: CheckboxListTile(
                      value: e.value['done'] == true,
                      onChanged: null,
                      title: Text('${e.value['title'] ?? ''}'),
                      subtitle: const Text(
                          'Checked off by the creator when done.'),
                    ),
                  )),
            const SizedBox(height: 16),
            if (cp.canRate) ...[
              const Text('Rate this creator',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              _RateRow(campaignId: cp.id),
              const SizedBox(height: 16),
            ] else if (cp.rating != null) ...[
              Row(children: [
                const Text('Your rating: ',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text('★' * cp.rating! +
                    '☆' * (5 - cp.rating!)),
              ]),
              const SizedBox(height: 16),
            ],
            if (viewerUid != cp.creatorId)
              AmberButton(
                label: 'Message creator',
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ChatThreadPage(
                        campaignId: cp.id,
                        title: cp.creatorName,
                        subtitle:
                            'Booking ${cp.bookingId} · ${cp.type}${cp.durationSeconds != null ? ' ${cp.durationSeconds}s' : ''}',
                        sender: 'client'))),
              ),
            ]),
          );
        },
      ),
    );
  }
}

class _TimelineItem extends StatelessWidget {
  final bool done;
  final String title;
  final String? subtitle;
  const _TimelineItem({required this.done, required this.title, this.subtitle});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done ? Colors.white : Colors.transparent,
                border: Border.all(
                    color: done ? Colors.white : MarketplaceTheme.faint,
                    width: 2),
              ),
              child: done
                  ? const Icon(Icons.check,
                      size: 12, color: MarketplaceTheme.bg)
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontWeight:
                              done ? FontWeight.bold : FontWeight.normal)),
                  if (subtitle != null)
                    Text(subtitle!,
                        style: const TextStyle(
                            color: MarketplaceTheme.muted, fontSize: 13)),
                ],
              ),
            ),
          ],
        ),
      );
}

class _RateRow extends StatefulWidget {
  final String campaignId;
  const _RateRow({required this.campaignId});
  @override
  State<_RateRow> createState() => _RateRowState();
}

class _RateRowState extends State<_RateRow> {
  int _picked = 0;
  bool _busy = false;
  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: Row(
            children: List.generate(5, (i) {
              final star = i + 1;
              return IconButton(
                // 5 stars at the 48px default + the Rate button overflow
                // narrow phones; 40px still taps fine.
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 40, minHeight: 40),
                icon: Icon(
                  star <= _picked ? Icons.star : Icons.star_border,
                  color: MarketplaceTheme.amber,
                ),
                onPressed: () => setState(() => _picked = star),
              );
            }),
          ),
        ),
        FilledButton(
          onPressed: _picked == 0 || _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  try {
                    await MarketplaceService.rateCampaign(
                        widget.campaignId, _picked);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text('Thanks, rating saved.')));
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Rating failed: $e')));
                    }
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: const Text('Rate', softWrap: false),
        ),
      ]);
}

// ---------------- Chat list ----------------

class ChatListPage extends StatefulWidget {
  const ChatListPage({super.key});
  @override
  State<ChatListPage> createState() => _ChatListPageState();
}

class _ChatListPageState extends State<ChatListPage> {
  String _query = '';
  final _search = TextEditingController();
  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return const Center(
          child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Sign in to see your chats.')));
    }
    return StreamBuilder<List<Campaign>>(
      stream: MarketplaceService.campaignsForUserStream(uid),
      builder: (c, s) {
        final all = s.data ?? [];
        final filtered = all.where((cp) {
          if (_query.isEmpty) return true;
          final q = _query.toLowerCase();
          return cp.title.toLowerCase().contains(q) ||
              cp.creatorName.toLowerCase().contains(q);
        }).toList();
        return ListView(padding: const EdgeInsets.all(16), children: [
          const Text('Messages',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const Text('Chats open after a booking',
              style: TextStyle(color: MarketplaceTheme.muted)),
          const SizedBox(height: 12),
          TextField(
            controller: _search,
            decoration: const InputDecoration(
              hintText: 'Search chats',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => _query = v.trim()),
          ),
          const SizedBox(height: 12),
          if (all.isEmpty)
            const EmptyState(
              title: 'No chats yet',
              body:
                  'Book a creator and the chat for that booking appears here. No phone numbers are shared.',
            )
          else if (filtered.isEmpty)
            const EmptyState(
                title: 'Nothing matches', body: 'Try a different search.')
          else
            ...filtered.asMap().entries.map((e) {
              final cp = e.value;
              final isCreator = uid == cp.creatorId;
              final lastSeen =
                  isCreator ? cp.creatorLastSeen : cp.clientLastSeen;
              final unread = cp.lastMessageAt != null &&
                  lastSeen != null &&
                  cp.lastMessageAt!.isAfter(lastSeen);
              final displayName =
                  isCreator ? cp.clientName : cp.creatorName;
              return FadeSlideIn(
                delayMs: e.key * 60,
                child: Card(
                child: ListTile(
                  leading: CreatorAvatar(
                      initials: displayName.isEmpty
                          ? '?'
                          : displayName[0].toUpperCase()),
                  title: Text(displayName),
                  subtitle: Text(
                      '${cp.lastMessageText ?? 'Booking ${cp.bookingId} · ${cp.type}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  trailing: unread
                      ? const MPBadge('New')
                      : Text(shortDate(cp.lastMessageAt),
                          style: const TextStyle(
                              color: MarketplaceTheme.muted, fontSize: 12)),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => ChatThreadPage(
                          campaignId: cp.id,
                          title: displayName,
                          subtitle:
                              'Booking ${cp.bookingId} · ${cp.type}${cp.durationSeconds != null ? ' ${cp.durationSeconds}s' : ''}',
                          sender: MarketplaceService.senderForUser(
                              uid: uid, campaign: cp, fallback: 'client')))),
                ),
                ),
              );
            }),
        ]);
      },
    );
  }
}

// ---------------- Chat thread ----------------

/// One thread widget, used by the public app (sender 'client') and the
/// admin app (sender 'creator'). The other side is whoever is not [sender].
class ChatThreadPage extends StatefulWidget {
  final String campaignId;
  final String title;
  final String subtitle;
  final String sender; // client | creator
  const ChatThreadPage({
    super.key,
    required this.campaignId,
    required this.title,
    required this.subtitle,
    required this.sender,
  });
  @override
  State<ChatThreadPage> createState() => _ChatThreadPageState();
}

class _ChatThreadPageState extends State<ChatThreadPage> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  int _shownCount = 0;
  bool _sending = false;
  // The side the signed-in user chats as, derived from the campaign
  // (fixes the old bug where a creator using the Chat tab sent as
  // 'client'). Falls back to the passed sender until the stream fires.
  String _sender = '';
  Campaign? _campaign;
  bool _healed = false;
  StreamSubscription<Campaign?>? _campaignSub;

  @override
  void dispose() {
    _campaignSub?.cancel();
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  /// New messages land at the bottom of the list; without this the
  /// latest message sits below the fold until the user scrolls.
  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    _sender = widget.sender;
    _campaignSub =
        MarketplaceService.campaignStream(widget.campaignId).listen((cp) {
      if (cp == null || !mounted) return;
      final first = _campaign == null;
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final derived = uid == null
          ? widget.sender
          : MarketplaceService.senderForUser(
              uid: uid, campaign: cp, fallback: widget.sender);
      setState(() {
        _sender = derived;
        _campaign = cp;
      });
      if (first) {
        MarketplaceService.markThreadSeen(widget.campaignId, derived);
      }
      if (derived == 'client' && !_healed) {
        _healed = true;
        MarketplaceService.healClientMessagedFlag(widget.campaignId);
      }
    });
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await MarketplaceService.sendMessage(
        campaignId: widget.campaignId,
        sender: _sender,
        text: text,
      );
      // Notify the other side's inbox. Push delivery itself comes from
      // the onNotificationCreated trigger once functions are deployed.
      // The recipient uid comes from the campaign (the other party);
      // without it the inbox item cannot be addressed, so it is skipped.
      final campaign =
          await MarketplaceService.campaignOnce(widget.campaignId);
      final otherUid = _sender == 'client'
          ? campaign?.creatorId
          : campaign?.clientUid;
      if (otherUid != null && otherUid.isNotEmpty) {
        await MarketplaceService.writeNotification(
          title: _sender == 'client'
              ? 'New message from client'
              : 'New message from creator',
          body: text.length > 80 ? '${text.substring(0, 80)}…' : text,
          screen: 'chat',
          refId: widget.campaignId,
          role: _sender == 'client' ? 'creator' : 'client',
          uid: otherUid,
        );
      }
      _text.clear();
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Message failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ownIsClient = _sender == 'client';
    // Chat initiation rule: a creator cannot write until the client
    // has messaged in this thread.
    final creatorBlocked =
        _sender == 'creator' && !(_campaign?.clientMessaged ?? false);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title),
            Text(widget.subtitle,
                style:
                    const TextStyle(color: MarketplaceTheme.muted, fontSize: 12)),
          ],
        ),
      ),
      body: Column(children: [
        Expanded(
          child: StreamBuilder<List<ChatMessage>>(
            stream: MarketplaceService.messagesStream(widget.campaignId),
            builder: (c, s) {
              final messages = s.data ?? [];
              if (messages.isEmpty) {
                return EmptyState(
                  title: 'No messages yet',
                  body: creatorBlocked
                      ? 'The client starts the conversation; you will reply here once they write.'
                      : 'Say hello. Discuss the brief, share files and confirm delivery here. No phone numbers are shared.',
                );
              }
              if (messages.length != _shownCount) {
                _shownCount = messages.length;
                _scrollToBottom();
              }
              return ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                itemCount: messages.length,
                itemBuilder: (c, i) {
                  final m = messages[i];
                  final own =
                      (m.sender == 'client') == ownIsClient;
                  return Align(
                    alignment:
                        own ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: BoxConstraints(
                          maxWidth:
                              MediaQuery.of(context).size.width * 0.82),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: own
                            ? MarketplaceTheme.amber
                            : MarketplaceTheme.card2,
                        borderRadius: BorderRadius.only(
                          topLeft: const Radius.circular(16),
                          topRight: const Radius.circular(16),
                          bottomLeft: Radius.circular(own ? 16 : 4),
                          bottomRight: Radius.circular(own ? 4 : 16),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (m.fileName != null)
                            Text('File: ${m.fileName}',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: own
                                        ? MarketplaceTheme.amberInk
                                        : Colors.white)),
                          Text(m.text,
                              style: TextStyle(
                                  color: own
                                      ? MarketplaceTheme.amberInk
                                      : Colors.white)),
                          if (m.createdAt != null)
                            Text(
                              '${m.createdAt!.hour.toString().padLeft(2, '0')}:${m.createdAt!.minute.toString().padLeft(2, '0')}',
                              style: TextStyle(
                                  fontSize: 11,
                                  color: own
                                      ? MarketplaceTheme.amberInk
                                      : MarketplaceTheme.muted),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          decoration: const BoxDecoration(
            color: MarketplaceTheme.panel,
            border: Border(top: BorderSide(color: MarketplaceTheme.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (creatorBlocked)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'The client starts the chat. You can reply once they write.',
                    style: TextStyle(color: MarketplaceTheme.muted),
                  ),
                ),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    enabled: !creatorBlocked,
                    decoration: InputDecoration(
                      hintText: creatorBlocked
                          ? 'The client messages first'
                          : 'Type a message',
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 48,
                  height: 48,
                  child: FilledButton(
                    onPressed:
                        (_sending || creatorBlocked) ? null : _send,
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.zero,
                      shape: const CircleBorder(),
                    ),
                    child: const Icon(Icons.send, size: 20),
                  ),
                ),
              ]),
            ],
          ),
        ),
      ]),
    );
  }
}

// ---------------- UPI payment ----------------

/// Per-creator UPI payment for one booking. The QR and the deep link come
/// from the creator's real UPI ID + the real booking amount. Status is the
/// true state machine from upi_service.dart: the page watches the booking
/// document, so a creator confirmation in the admin app flips this screen
/// to paid live. Nothing here marks a payment paid on its own.
class UpiPaymentPage extends StatefulWidget {
  final String bookingId;
  final String creatorId;
  final String creatorName;
  final String upiId;
  final double amount;
  const UpiPaymentPage({
    super.key,
    required this.bookingId,
    required this.creatorId,
    required this.creatorName,
    required this.upiId,
    required this.amount,
  });
  @override
  State<UpiPaymentPage> createState() => _UpiPaymentPageState();
}

class _UpiPaymentPageState extends State<UpiPaymentPage>
    with WidgetsBindingObserver {
  UpiStatus _upi = UpiStatus.initiated;
  String? _note;
  bool _launching = false;
  late final String _upiUri;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _upiUri = buildUpiUri(
      upiId: widget.upiId,
      amount: widget.amount,
      note: 'हमर Creators booking ${widget.bookingId}',
      transactionRef: widget.bookingId,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The user came back from the UPI app. The result is genuinely
    // unknown: show 'returned / awaiting creator confirmation', never a
    // success. The creator confirms receipt in the admin app.
    if (state == AppLifecycleState.resumed &&
        _upi == UpiStatus.initiated) {
      setState(() => _upi = UpiStatus.returned);
      FirestoreService.setBookingUpiStatus(widget.bookingId, 'returned');
    }
  }

  Future<void> _pay() async {
    setState(() => _launching = true);
    try {
      final ok = await launchUpi(_upiUri);
      if (!ok) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  'No UPI app found on this phone. Install Google Pay, PhonePe or Paytm and try again.')));
        }
        return;
      }
      await FirestoreService.setBookingUpiStatus(
          widget.bookingId, 'initiated');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'UPI app opened. Pay there, then return here. The status updates after the creator confirms receipt.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('UPI failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Pay ${widget.creatorName}')),
      body: StreamBuilder<Map<String, dynamic>?>(
        stream: FirestoreService.bookingDocStream(widget.bookingId),
        builder: (c, s) {
          final data = s.data;
          final paymentStatus =
              (data?['paymentStatus'] ?? 'pending_payment') as String;
          final upiStatus = (data?['upiStatus'] as String?) ?? 'initiated';
          final paid = paymentStatus == 'paid';
          final failed = paymentStatus == 'failed';
          // The document is the source of truth for the UPI attempt state:
          // a return recorded on an earlier visit survives reopening.
          final UpiStatus shownUpi;
          switch (upiStatus) {
            case 'returned':
              shownUpi = UpiStatus.returned;
            case 'awaitingConfirmation':
              shownUpi = UpiStatus.awaitingConfirmation;
            case 'failed':
              shownUpi = UpiStatus.failed;
            default:
              shownUpi = _upi;
          }
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text('Booking total ${inr(widget.amount)}',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(children: [
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(12),
                    child: QrImageView(
                      data: _upiUri,
                      version: QrVersions.auto,
                      size: 180,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                      'Scan with any UPI app, or tap Pay to open it with the amount filled in.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: MarketplaceTheme.muted)),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                title: const Text('Creator UPI ID'),
                subtitle: Text(widget.upiId),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              color: paid
                  ? MarketplaceTheme.card
                  : MarketplaceTheme.card2,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      paid
                          ? 'Payment successful'
                          : failed
                              ? 'Payment failed'
                              : upiStatusLabel(shownUpi),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      paid
                          ? '${inr(widget.amount)} paid to ${widget.creatorName}. Your booking is confirmed.'
                          : failed
                              ? 'The payment did not go through. If money was deducted, it returns to your account as per your bank timeline.'
                              : 'UPI has no automatic confirmation. After you pay, the creator confirms receipt in the app and this screen turns to paid. Until then the payment is not counted as done.',
                      style: const TextStyle(
                          color: MarketplaceTheme.muted, fontSize: 13),
                    ),
                    if (_note != null) ...[
                      const SizedBox(height: 4),
                      Text(_note!,
                          style: const TextStyle(fontSize: 13)),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (!paid && !failed) ...[
              AmberButton(
                label: _launching
                    ? 'Opening UPI app…'
                    : 'Pay ${inr(widget.amount)} by UPI',
                onPressed: _launching ? null : _pay,
              ),
              const SizedBox(height: 8),
              GhostButton(
                label: 'Refresh status',
                onPressed: () async {
                  final fresh =
                      await FirestoreService.bookingDocOnce(widget.bookingId);
                  if (!mounted) return;
                  final st =
                      (fresh?['paymentStatus'] ?? 'pending_payment') as String;
                  setState(() {
                    _note = st == 'paid'
                        ? 'Creator confirmed receipt just now.'
                        : 'Still ${st == 'pending_payment' ? 'waiting for creator confirmation' : st}.';
                  });
                },
              ),
              const SizedBox(height: 8),
              GhostButton(
                label: 'View campaign',
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) =>
                        CampaignDetailPage(campaignId: widget.bookingId))),
              ),
            ] else ...[
              AmberButton(
                label: 'View campaign',
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) =>
                        CampaignDetailPage(campaignId: widget.bookingId))),
              ),
              if (failed) ...[
                const SizedBox(height: 8),
                GhostButton(
                  label: 'Retry payment',
                  onPressed: () async {
                    await FirestoreService.setBookingUpiStatus(
                        widget.bookingId, 'initiated');
                    setState(() => _upi = UpiStatus.initiated);
                  },
                ),
              ],
            ],
          ]);
        },
      ),
    );
  }
}
