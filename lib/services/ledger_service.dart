import '../database/database_helper.dart';
import '../models/contact.dart';
import '../models/group.dart';
import '../models/shared_transaction.dart';
import '../models/group_member_model.dart';
import '../services/sync_service.dart';
import 'package:uuid/uuid.dart';

class LedgerService {
  final DatabaseHelper _database = DatabaseHelper.instance;

  // --- CONTACTS ---

  Future<String> addContact({
    required String userId,
    required String originalName,
    required String customNickname,
    int? avatarId,
  }) async {
    final now = DateTime.now();
    final contact = ContactModel(
      userId: userId,
      originalName: originalName,
      customNickname: customNickname,
      avatarId: avatarId,
      createdAt: now,
      updatedAt: now,
    );
    return await _database.insertContact(contact);
  }

  Future<List<ContactModel>> getContacts() async {
    return await _database.getContacts();
  }

  Future<ContactModel?> getContactById(String id) async {
    return await _database.getContactById(id);
  }

  Future<int> updateContact(ContactModel contact) async {
    final updated = contact.copyWith(updatedAt: DateTime.now());
    return await _database.updateContact(updated);
  }

  Future<int> deleteContact(String id) async {
    return await _database.deleteContact(id);
  }

  /// Deletes a contact locally and triggers sync so the backend severs the
  /// mutual link and emits a `contacts` sync event to the counterpart.
  Future<void> deleteContactWithSync(ContactModel contact) async {
    final String identifier =
        (contact.id?.isNotEmpty == true) ? contact.id! : contact.userId;
    await deleteContact(identifier);
    SyncService().processSyncQueue();
  }

  /// Sets the cutoff timestamp to hide historical transactions for a 1-on-1 contact.
  Future<void> clearContactHistory({
    required String contactId,
  }) async {
    final now = DateTime.now();
    await _database.updateContactClearedAt(
      contactId: contactId,
      clearedAt: now,
    );

    // Trigger immediate background sync
    SyncService().processSyncQueue();
  }

  // --- GROUPS ---

  Future<String> createGroup({
    required String title,
    int badgeEmojiIndex = 0,
    required String createdBy,
    required List<GroupMemberModel> members,
  }) async {
    final now = DateTime.now();
    final group = GroupModel(
      title: title,
      badgeEmojiIndex: badgeEmojiIndex,
      createdBy: createdBy,
      createdAt: now,
      updatedAt: now,
    );
    return await _database.insertGroup(group, members);
  }

  Future<List<GroupModel>> getGroups() async {
    return await _database.getGroups();
  }

  Future<GroupModel?> getGroupById(String id) async {
    return await _database.getGroupById(id);
  }

  Future<int> updateGroup(GroupModel group, List<GroupMemberModel> members) async {
    final updated = group.copyWith(updatedAt: DateTime.now());
    return await _database.updateGroup(updated, members);
  }

  Future<int> deleteGroup(String id) async {
    return await _database.deleteGroup(id);
  }

  Future<int> exitGroup({
    required String groupId,
    required String userId,
  }) async {
    return await _database.exitGroup(groupId: groupId, userId: userId);
  }

  Future<int> addMemberToGroup({
    required String groupId,
    required String userId,
    required String displayName,
  }) async {
    final member = GroupMemberModel(
      groupId: groupId,
      userId: userId,
      displayName: displayName,
      joinedAt: DateTime.now(),
    );
    return await _database.addMemberToGroup(member);
  }

  Future<int> removeMemberFromGroup(int memberId) async {
    return await _database.removeMemberFromGroup(memberId);
  }

  /// Sets the cutoff timestamp to hide historical transactions for the current user in a group.
  Future<void> clearGroupHistoryForUser({
    required String groupId,
    required String userId,
  }) async {
    final now = DateTime.now();
    await _database.updateGroupMemberClearedAt(
      groupId: groupId,
      userId: userId,
      clearedAt: now,
    );

    // Trigger immediate background sync
    SyncService().processSyncQueue();
  }

  // --- SHARED TRANSACTIONS & SETTLEMENTS ---

  Future<String> addSharedTransaction(SharedTransactionModel tx) async {
    final now = DateTime.now();
    final newTx = tx.copyWith(createdAt: now, updatedAt: now);
    return await _database.insertSharedTransaction(newTx);
  }

  Future<List<SharedTransactionModel>> getTransactionsForContact(
    String contactId,
  ) async {
    return await _database.getSharedTransactionsByContact(contactId);
  }

  Future<List<SharedTransactionModel>> getTransactionsForGroup(
    String groupId,
  ) async {
    return await _database.getSharedTransactionsByGroup(groupId);
  }

  Future<SharedTransactionModel?> getSharedTransactionById(String id) async {
    return await _database.getSharedTransactionById(id);
  }

  Future<int> updateSharedTransaction(
    SharedTransactionModel tx, {
    required String actorId,
    required String actorName,
  }) async {
    final updated = tx.copyWith(updatedAt: DateTime.now());
    return await _database.updateSharedTransaction(
      updated,
      actorId: actorId,
      actorName: actorName,
    );
  }

  Future<int> deleteSharedTransaction(String id) async {
    return await _database.deleteSharedTransaction(id);
  }

  /// Fetches group transactions filtered by the current user's cleared_at cutoff.
  Future<List<SharedTransactionModel>> getTransactionsForGroupForUser({
    required String groupId,
    required String currentUserId,
  }) async {
    return await _database.getSharedTransactionsByGroupForUser(
      groupId: groupId,
      currentUserId: currentUserId,
    );
  }

  // --- BALANCE CALCULATIONS ---

 /// Calculates net 1-on-1 balance between current user and a contact.
  /// Positive: Contact owes current user.
  /// Negative: Current user owes contact.
  Future<double> getContactNetBalance({
    required String contactId,
    required String currentUserId,
    String? currentUserName,
  }) async {
    final txs = await _database.getSharedTransactionsByContact(contactId);
    double balance = 0.0;

    final normalizedUserName = (currentUserName ?? 'You').trim().toLowerCase();

    for (final tx in txs) {
      final txPayerName = tx.paidByName.trim().toLowerCase();

      final isCurrentUserPayer = tx.paidByUserId == currentUserId ||
          txPayerName == 'you' ||
          txPayerName == normalizedUserName;

      if (tx.isSettlement) {
        // Direct settlement: whoever paid increases their credit
        if (isCurrentUserPayer) {
          balance += tx.baseAmount;
        } else {
          balance -= tx.baseAmount;
        }
      } else {
        // Standard expense: check if custom splitDetails exist
        if (tx.splitDetails != null && tx.splitDetails!.isNotEmpty) {
          final userShare = tx.splitDetails![currentUserId] ?? 0.0;
          if (isCurrentUserPayer) {
            // Payer is owed everything except their own share
            balance += (tx.baseAmount - userShare);
          } else {
            // Non-payer owes their designated share
            balance -= userShare;
          }
        } else {
          // Default 1-on-1: split 50/50
          final share = tx.baseAmount / 2.0;
          if (isCurrentUserPayer) {
            balance += share;
          } else {
            balance -= share;
          }
        }
      }
    }

    return balance;
  }

  /// Calculates current user's net position within a group.
  /// Positive: Group owes current user.
  /// Negative: Current user owes group.
  /*Future<double> getGroupNetBalance({
    required String groupId,
    required String currentUserId,
    String? currentUserName,
  }) async {
    final group = await _database.getGroupById(groupId);
    if (group == null || group.members.isEmpty) return 0.0;

    final txs = await _database.getSharedTransactionsByGroup(groupId);
    final memberCount = group.members.length;
    double netBalance = 0.0;

    final normalizedUserName = (currentUserName ?? 'You').trim().toLowerCase();

    for (final tx in txs) {
      final txPayerName = tx.paidByName.trim().toLowerCase();
      final isCurrentUserPayer = tx.paidByUserId == currentUserId ||
          txPayerName == 'you' ||
          txPayerName == normalizedUserName;

      // 1. If custom split details are provided (e.g., A paid B directly as settlement)
      if (tx.splitDetails != null && tx.splitDetails!.isNotEmpty) {
        final currentUserShare = tx.splitDetails![currentUserId] ?? 0.0;

        if (isCurrentUserPayer) {
          // Current user paid: they are owed everything except what was meant for themselves
          netBalance += (tx.baseAmount - currentUserShare);
        } else {
          // Someone else paid: current user only owes whatever is assigned to them in splitDetails
          netBalance -= currentUserShare;
        }
      } else {
        // 2. Fallback: equal split among all group members
        final splitShare = tx.baseAmount / memberCount;

        if (isCurrentUserPayer) {
          netBalance += (tx.baseAmount - splitShare);
        } else {
          netBalance -= splitShare;
        }
      }
    }

    return netBalance;
  }
*/

  /// Calculates current user's net position within a group.
  /// Positive: Group owes current user.
  /// Negative: Current user owes group.
  Future<double> getGroupNetBalance({
    required String groupId,
    required String currentUserId,
    String? currentUserName,
  }) async {
    final members = await _database.getGroupMembers(groupId);
    if (members.isEmpty) return 0.0;

    final txs = await _database.getSharedTransactionsByGroup(groupId);
    final int memberCount = members.length;
    final Map<String, double> balancesMap = {};
    for (var m in members) {
      balancesMap[m.userId] = 0.0;
    }

    final normalizedUserName = (currentUserName ?? 'You').trim().toLowerCase();

    for (final tx in txs) {
      final double totalBase = tx.baseAmount;

      // Match payer by either userId or displayName
      final payerMember = members.firstWhere(
        (m) =>
            m.userId == tx.paidByUserId ||
            m.displayName.trim().toLowerCase() ==
                tx.paidByName.trim().toLowerCase(),
        orElse: () => GroupMemberModel(
          groupId: groupId,
          userId: tx.paidByUserId,
          displayName: tx.paidByName,
          joinedAt: DateTime.now(),
        ),
      );

      final resolvedPayerId = payerMember.userId;

      if (tx.splitDetails != null && tx.splitDetails!.isNotEmpty) {
        // Custom Split / Settlement: Allocate exactly as specified in splitDetails
        for (final entry in tx.splitDetails!.entries) {
          final recipientIdOrName = entry.key;
          final double allocatedAmount = entry.value;

          // Convert allocated amount to base USD
          final double shareBase = (tx.totalAmount > 0)
              ? (allocatedAmount / tx.totalAmount) * totalBase
              : allocatedAmount;

          // Resolve recipient member
          final recipientMember = members.firstWhere(
            (m) =>
                m.userId == recipientIdOrName ||
                m.displayName.trim().toLowerCase() ==
                    recipientIdOrName.trim().toLowerCase(),
            orElse: () => GroupMemberModel(
              groupId: groupId,
              userId: recipientIdOrName,
              displayName: recipientIdOrName,
              joinedAt: DateTime.now(),
            ),
          );

          final resolvedRecipientId = recipientMember.userId;

          balancesMap[resolvedPayerId] =
              (balancesMap[resolvedPayerId] ?? 0.0) + shareBase;
          balancesMap[resolvedRecipientId] =
              (balancesMap[resolvedRecipientId] ?? 0.0) - shareBase;
        }
      } else {
        // Fallback: Equal split
        final splitShare = totalBase / memberCount;

        balancesMap[resolvedPayerId] =
            (balancesMap[resolvedPayerId] ?? 0.0) + (totalBase - splitShare);

        for (var m in members) {
          if (m.userId != resolvedPayerId) {
            balancesMap[m.userId] = (balancesMap[m.userId] ?? 0.0) - splitShare;
          }
        }
      }
    }

    // Match the current user identity exactly as GroupDetailScreen does
    final selfMember = members.firstWhere(
      (m) =>
          m.userId == currentUserId ||
          m.displayName.trim().toLowerCase() == 'you' ||
          m.displayName.trim().toLowerCase() == normalizedUserName,
      orElse: () => GroupMemberModel(
        groupId: groupId,
        userId: currentUserId,
        displayName: currentUserName ?? 'You',
        joinedAt: DateTime.now(),
      ),
    );

    return balancesMap[selfMember.userId] ?? balancesMap[currentUserId] ?? 0.0;
  }

  /// Records a settlement payment between two parties (1-on-1 or within a group).
  /// Saves to SQLite and automatically enqueues for cloud sync.
  Future<String> recordSettlement({
    String? contactId,
    String? groupId,
    required String payerId,
    required String payerName,
    required String recipientId,
    required double amount,
    required String currency,
    double exchangeRate = 1.0,
  }) async {
    final now = DateTime.now();
    final double calculatedBase = amount * (exchangeRate > 0 ? exchangeRate : 1.0);

    final settlementTx = SharedTransactionModel(
      contactId: contactId,
      groupId: groupId,
      title: "Settlement Payment",
      totalAmount: amount,
      currency: currency,
      exchangeRate: exchangeRate,
      baseAmount: calculatedBase,
      paidByUserId: payerId,
      paidByName: payerName,
      splitType: 'EXACT',
      splitDetails: {
        recipientId: amount,
      },
      isSettlement: true,
      date: now,
      createdAt: now,
      updatedAt: now,
    );

    // insertSharedTransaction atomically writes to SQLite and enqueues sync
    return await _database.insertSharedTransaction(settlementTx);
  }


  Future<void> addContactFromGroupMember({
  required String userId,
  required String displayName,
}) async {
  final now = DateTime.now();
  final newContact = ContactModel(
      id: Uuid().v4(),
      userId: userId,
      customNickname: '',
      originalName: displayName,
      createdAt: now,
      updatedAt: now,
    );

  await _database.insertContact(newContact);
  SyncService().processSyncQueue();
}


/// Settles all outstanding group balances using debt minimization (Greedy Algorithm).
  /// Brings all members' balances to exactly 0.00 in the base currency.
  Future<int> settleAllGroupBalances({
    required String groupId,
    required String currency,
    required double exchangeRate,
  }) async {
    final group = await _database.getGroupById(groupId);
    if (group == null || group.members.isEmpty) return 0;

    final members = group.members;
    final txs = await _database.getSharedTransactionsByGroup(groupId);
    final memberCount = members.length;

    // 1. Calculate each member's net position in base USD
    final Map<String, double> balances = {};
    for (var m in members) {
      balances[m.userId] = 0.0;
    }

    for (final tx in txs) {
      final double totalBase = tx.baseAmount;

      // Handle custom splits (including prior settlements)
      if (tx.splitDetails != null && tx.splitDetails!.isNotEmpty) {
        final payerId = tx.paidByUserId;
        for (final entry in tx.splitDetails!.entries) {
          final recipientId = entry.key;
          // Calculate base amount for this specific split allocation
          final shareBase = (tx.totalAmount > 0)
              ? (entry.value / tx.totalAmount) * totalBase
              : entry.value;

          balances[payerId] = (balances[payerId] ?? 0.0) + shareBase;
          balances[recipientId] = (balances[recipientId] ?? 0.0) - shareBase;
        }
      } else {
        // Fallback: equal split
        final splitShare = totalBase / memberCount;
        final payerId = tx.paidByUserId;

        balances[payerId] = (balances[payerId] ?? 0.0) + (totalBase - splitShare);
        for (var m in members) {
          if (m.userId != payerId) {
            balances[m.userId] = (balances[m.userId] ?? 0.0) - splitShare;
          }
        }
      }
    }

    // 2. Separate into debtors (< 0) and creditors (> 0)
    final List<MapEntry<String, double>> debtors = [];
    final List<MapEntry<String, double>> creditors = [];

    balances.forEach((userId, balance) {
      if (balance < -0.009) {
        debtors.add(MapEntry(userId, balance.abs()));
      } else if (balance > 0.009) {
        creditors.add(MapEntry(userId, balance));
      }
    });

    if (debtors.isEmpty || creditors.isEmpty) return 0;

    int settlementsCount = 0;
    int dIdx = 0;
    int cIdx = 0;

    // 3. Greedy debt matching: minimal transactions
    while (dIdx < debtors.length && cIdx < creditors.length) {
      final debtorId = debtors[dIdx].key;
      final debtorOwesBase = debtors[dIdx].value;

      final creditorId = creditors[cIdx].key;
      final creditorGetsBase = creditors[cIdx].value;

      final settleAmountBase = debtorOwesBase < creditorGetsBase
          ? debtorOwesBase
          : creditorGetsBase;

      final payerName = members
          .firstWhere(
            (m) => m.userId == debtorId,
            orElse: () => GroupMemberModel(
              groupId: groupId,
              userId: debtorId,
              displayName: 'Member',
              joinedAt: DateTime.now(),
            ),
          )
          .displayName;

      final recipientName = members
          .firstWhere(
            (m) => m.userId == creditorId,
            orElse: () => GroupMemberModel(
              groupId: groupId,
              userId: creditorId,
              displayName: 'Member',
              joinedAt: DateTime.now(),
            ),
          )
          .displayName;

      // Convert base USD amount to target viewing currency
      final double effectiveRate = exchangeRate > 0 ? exchangeRate : 1.0;
      final double displayAmount = (currency == "USD")
          ? settleAmountBase
          : settleAmountBase / effectiveRate;

      await recordSettlement(
        groupId: groupId,
        payerId: debtorId,
        payerName: payerName,
        recipientId: creditorId,
        amount: displayAmount,
        currency: currency,
        exchangeRate: effectiveRate,
      );

      settlementsCount++;

      // Adjust remaining balances
      final remainingDebtor = debtorOwesBase - settleAmountBase;
      final remainingCreditor = creditorGetsBase - settleAmountBase;

      if (remainingDebtor <= 0.009) {
        dIdx++;
      } else {
        debtors[dIdx] = MapEntry(debtorId, remainingDebtor);
      }

      if (remainingCreditor <= 0.009) {
        cIdx++;
      } else {
        creditors[cIdx] = MapEntry(creditorId, remainingCreditor);
      }
    }

    SyncService().processSyncQueue();
    return settlementsCount;
  }


  /// Settles only the current user's net position within a group.
  /// Generates settlements only where the current user is either the payer or recipient,
  /// leaving balances between other group members intact.
  Future<int> settleUserGroupShare({
    required String groupId,
    required String currentUserId,
    required String currentUserName,
    required String currency,
    required double exchangeRate,
  }) async {
    final group = await _database.getGroupById(groupId);
    if (group == null || group.members.isEmpty) return 0;

    final members = group.members;
    final txs = await _database.getSharedTransactionsByGroup(groupId);
    final memberCount = members.length;

    // 1. Calculate each member's net position in base USD
    final Map<String, double> balances = {};
    for (var m in members) {
      balances[m.userId] = 0.0;
    }

    final normalizedUserName = currentUserName.trim().toLowerCase();

    for (final tx in txs) {
      final double totalBase = tx.baseAmount;

      if (tx.splitDetails != null && tx.splitDetails!.isNotEmpty) {
        final payerId = tx.paidByUserId;
        for (final entry in tx.splitDetails!.entries) {
          final recipientId = entry.key;
          final shareBase = (tx.totalAmount > 0)
              ? (entry.value / tx.totalAmount) * totalBase
              : entry.value;

          balances[payerId] = (balances[payerId] ?? 0.0) + shareBase;
          balances[recipientId] = (balances[recipientId] ?? 0.0) - shareBase;
        }
      } else {
        final splitShare = totalBase / memberCount;
        final payerId = tx.paidByUserId;

        balances[payerId] = (balances[payerId] ?? 0.0) + (totalBase - splitShare);
        for (var m in members) {
          if (m.userId != payerId) {
            balances[m.userId] = (balances[m.userId] ?? 0.0) - splitShare;
          }
        }
      }
    }

    // Resolve current user member object & balance
    final userMember = members.firstWhere(
      (m) =>
          m.userId == currentUserId ||
          m.displayName.trim().toLowerCase() == 'you' ||
          m.displayName.trim().toLowerCase() == normalizedUserName,
      orElse: () => GroupMemberModel(
        groupId: groupId,
        userId: currentUserId,
        displayName: currentUserName,
        joinedAt: DateTime.now(),
      ),
    );

    final resolvedUserId = userMember.userId;
    double userBalance = balances[resolvedUserId] ?? balances[currentUserId] ?? 0.0;

    // If user has no balance to settle, exit early
    if (userBalance.abs() <= 0.009) return 0;

    int settlementsCount = 0;
    final double effectiveRate = exchangeRate > 0 ? exchangeRate : 1.0;

    // 2. Settle based on user debt or credit
    if (userBalance < -0.009) {
      // User owes money: user pays members who are owed (creditors)
      double remainingDebt = userBalance.abs();

      // Collect members who are creditors (excluding the user)
      final creditors = balances.entries
          .where((e) => e.key != resolvedUserId && e.value > 0.009)
          .toList()
        ..sort((a, b) => b.value.compareTo(a.value)); // Highest creditor first

      for (final creditor in creditors) {
        if (remainingDebt <= 0.009) break;

        final creditorId = creditor.key;
        final creditorCredit = creditor.value;

        final settleAmountBase = remainingDebt < creditorCredit ? remainingDebt : creditorCredit;

        final recipientName = members
            .firstWhere(
              (m) => m.userId == creditorId,
              orElse: () => GroupMemberModel(
                groupId: groupId,
                userId: creditorId,
                displayName: 'Member',
                joinedAt: DateTime.now(),
              ),
            )
            .displayName;

        final double displayAmount = (currency == "USD")
            ? settleAmountBase
            : settleAmountBase / effectiveRate;

        await recordSettlement(
          groupId: groupId,
          payerId: resolvedUserId,
          payerName: currentUserName,
          recipientId: creditorId,
          amount: displayAmount,
          currency: currency,
          exchangeRate: effectiveRate,
        );

        settlementsCount++;
        remainingDebt -= settleAmountBase;
      }
    } else if (userBalance > 0.009) {
      // User is owed money: debtors pay the user
      double remainingCredit = userBalance;

      // Collect members who are debtors (excluding the user)
      final debtors = balances.entries
          .where((e) => e.key != resolvedUserId && e.value < -0.009)
          .toList()
        ..sort((a, b) => a.value.compareTo(b.value)); // Biggest debtor first (most negative)

      for (final debtor in debtors) {
        if (remainingCredit <= 0.009) break;

        final debtorId = debtor.key;
        final debtorDebt = debtor.value.abs();

        final settleAmountBase = remainingCredit < debtorDebt ? remainingCredit : debtorDebt;

        final payerName = members
            .firstWhere(
              (m) => m.userId == debtorId,
              orElse: () => GroupMemberModel(
                groupId: groupId,
                userId: debtorId,
                displayName: 'Member',
                joinedAt: DateTime.now(),
              ),
            )
            .displayName;

        final double displayAmount = (currency == "USD")
            ? settleAmountBase
            : settleAmountBase / effectiveRate;

        await recordSettlement(
          groupId: groupId,
          payerId: debtorId,
          payerName: payerName,
          recipientId: resolvedUserId,
          amount: displayAmount,
          currency: currency,
          exchangeRate: effectiveRate,
        );

        settlementsCount++;
        remainingCredit -= settleAmountBase;
      }
    }

    SyncService().processSyncQueue();
    return settlementsCount;
  }



  /// Settles the entire 1-on-1 net balance between the current user and a contact.
  /// Automatically resolves payer/recipient roles based on who owes whom,
  /// converts to the target currency, and pushes to SQLite & Sync Queue.
  Future<bool> settleContactBalance({
    required String contactId,
    required String currentUserId,
    required String currentUserName,
    required String currency,
    required double exchangeRate,
  }) async {
    // 1. Calculate current 1-on-1 net balance in base USD
    final double netBalanceBase = await getContactNetBalance(
      contactId: contactId,
      currentUserId: currentUserId,
      currentUserName: currentUserName,
    );

    // If already settled, exit early
    if (netBalanceBase.abs() <= 0.009) return false;

    // 2. Fetch contact info to retrieve their stored userId and name
    final contact = await _database.getContactById(contactId);
    if (contact == null) return false;

    // 3. Resolve who is paying whom
    // Negative balance: User owes contact -> User pays Contact
    // Positive balance: Contact owes user -> Contact pays User
    final bool isUserPayer = netBalanceBase < -0.009;

    final String payerId = isUserPayer ? currentUserId : contact.userId;
    final String payerName = isUserPayer ? currentUserName : contact.displayName;

    final String recipientId = isUserPayer ? contact.userId : currentUserId;

    // 4. Convert base amount to display currency
    final double effectiveRate = exchangeRate > 0 ? exchangeRate : 1.0;
    final double absAmountBase = netBalanceBase.abs();
    final double displayAmount = (currency == "USD")
        ? absAmountBase
        : absAmountBase / effectiveRate;

    // 5. Record the settlement
    await recordSettlement(
      contactId: contactId,
      payerId: payerId,
      payerName: payerName,
      recipientId: recipientId,
      amount: displayAmount,
      currency: currency,
      exchangeRate: effectiveRate,
    );

    SyncService().processSyncQueue();
    return true;
  }



  /// Computes net base USD balances for all members in a group.
/// Returns a map of member userId -> net balance (positive = owed, negative = owes).
Future <Map<String, double>> getGroupBalancesMap(String groupId) async {
  final members = await _database.getGroupMembers(groupId);
  if (members.isEmpty) return {};

  final txs = await _database.getSharedTransactionsByGroup(groupId);
  final int memberCount = members.length;
  final Map<String, double> balancesMap = {for (var m in members) m.userId: 0.0};

  for (final tx in txs) {
    final double totalBase = tx.baseAmount;

    // Match payer
    final payerMember = members.firstWhere(
      (m) =>
          m.userId == tx.paidByUserId ||
          m.displayName.trim().toLowerCase() == tx.paidByName.trim().toLowerCase(),
      orElse: () => GroupMemberModel(
        groupId: groupId,
        userId: tx.paidByUserId,
        displayName: tx.paidByName,
        joinedAt: DateTime.now(),
      ),
    );

    final resolvedPayerId = payerMember.userId;

    if (tx.splitDetails != null && tx.splitDetails!.isNotEmpty) {
      for (final entry in tx.splitDetails!.entries) {
        final recipientIdOrName = entry.key;
        final double allocatedAmount = entry.value;

        final double shareBase = (tx.totalAmount > 0)
            ? (allocatedAmount / tx.totalAmount) * totalBase
            : allocatedAmount;

        final recipientMember = members.firstWhere(
          (m) =>
              m.userId == recipientIdOrName ||
              m.displayName.trim().toLowerCase() == recipientIdOrName.trim().toLowerCase(),
          orElse: () => GroupMemberModel(
            groupId: groupId,
            userId: recipientIdOrName,
            displayName: recipientIdOrName,
            joinedAt: DateTime.now(),
          ),
        );

        final resolvedRecipientId = recipientMember.userId;

        balancesMap[resolvedPayerId] = (balancesMap[resolvedPayerId] ?? 0.0) + shareBase;
        balancesMap[resolvedRecipientId] = (balancesMap[resolvedRecipientId] ?? 0.0) - shareBase;
      }
    } else {
      final splitShare = totalBase / memberCount;
      balancesMap[resolvedPayerId] = (balancesMap[resolvedPayerId] ?? 0.0) + (totalBase - splitShare);

      for (var m in members) {
        if (m.userId != resolvedPayerId) {
          balancesMap[m.userId] = (balancesMap[m.userId] ?? 0.0) - splitShare;
        }
      }
    }
  }

  return balancesMap;
}


}