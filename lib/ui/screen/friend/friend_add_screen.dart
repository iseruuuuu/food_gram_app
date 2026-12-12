import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:food_gram_app/core/analytics/analytics_event.dart';
import 'package:food_gram_app/core/analytics/firebase_analytics_service.dart';
import 'package:food_gram_app/core/theme/app_theme.dart';
import 'package:food_gram_app/core/utils/helpers/snack_bar_helper.dart';
import 'package:food_gram_app/core/utils/provider/loading.dart';
import 'package:food_gram_app/gen/strings.g.dart';
import 'package:food_gram_app/ui/component/app_elevated_button.dart';
import 'package:food_gram_app/ui/component/app_profile_image.dart';
import 'package:food_gram_app/ui/component/loading/app_overlay_loading.dart';
import 'package:food_gram_app/ui/screen/friend/friend_add_view_model.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class FriendAddScreen extends HookConsumerWidget {
  const FriendAddScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useEffect(
      () {
        ref
            .read(firebaseAnalyticsServiceProvider)
            .logEventUnawaited(name: AnalyticsEvent.friendAddOpen);
        return null;
      },
      const [],
    );
    final t = Translations.of(context);
    final state = ref.watch(friendAddViewModelProvider());
    final loading = ref.watch(loadingProvider);
    final codeController = useTextEditingController();
    final scheme = Theme.of(context).colorScheme;
    final onSurface = scheme.onSurface;

    Future<void> copyMyCode() async {
      final code = state.myFriendCode;
      if (code.isEmpty) {
        SnackBarHelper().openErrorSnackBar(context, t.friend.codeMissing, '');
        return;
      }
      await Clipboard.setData(ClipboardData(text: code));
      if (!context.mounted) {
        return;
      }
      SnackBarHelper().openSuccessSnackBar(context, t.friend.copied, '');
    }

    return GestureDetector(
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Theme.of(context).brightness == Brightness.light
              ? Colors.white
              : scheme.surface,
          surfaceTintColor: Theme.of(context).brightness == Brightness.light
              ? Colors.white
              : scheme.surface,
          title: Text(
            t.friend.manageTitle,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
          centerTitle: true,
          elevation: 0.5,
          leading: IconButton(
            onPressed: () => context.pop(),
            icon: Icon(
              Icons.close,
              size: 32,
              color: onSurface,
            ),
          ),
        ),
        body: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.friend.yourCode,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const Gap(12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 18,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Text(
                      state.isLoadingCode
                          ? '...'
                          : (state.myFriendCode.isEmpty
                                ? '-'
                                : state.myFriendCode),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                        color: onSurface,
                      ),
                    ),
                  ),
                  const Gap(16),
                  Center(
                    child: AppElevatedButton(
                      onPressed: copyMyCode,
                      title: t.friend.copy,
                      horizontalInset: 80,
                    ),
                  ),
                  const Gap(32),
                  Divider(color: scheme.outlineVariant),
                  const Gap(32),
                  Text(
                    t.friend.inputLabel,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const Gap(12),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: TextField(
                      controller: codeController,
                      keyboardType: TextInputType.visiblePassword,
                      textCapitalization: TextCapitalization.characters,
                      autocorrect: false,
                      enableSuggestions: false,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp('[a-zA-Z0-9]'),
                        ),
                        TextInputFormatter.withFunction((oldValue, newValue) {
                          return newValue.copyWith(
                            text: newValue.text.toUpperCase(),
                          );
                        }),
                      ],
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: onSurface,
                        fontSize: 16,
                        letterSpacing: 1.2,
                      ),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        hintText: t.friend.inputHint,
                        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                  const Gap(24),
                  Center(
                    child: AppElevatedButton(
                      onPressed: () async {
                        final added = await ref
                            .read(friendAddViewModelProvider().notifier)
                            .addFriend(context, codeController.text);
                        if (added && context.mounted) {
                          codeController.clear();
                        }
                      },
                      title: t.friend.sendRequest,
                      backgroundColor: AppTheme.primaryOrange,
                      horizontalInset: 40,
                    ),
                  ),
                  const Gap(32),
                  Divider(color: scheme.outlineVariant),
                  const Gap(24),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t.friend.incomingTitle,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: t.friend.refreshRequests,
                        onPressed:
                            state.isLoadingRequests ||
                                state.processingRequestIds.isNotEmpty
                            ? null
                            : () => ref
                                  .read(
                                    friendAddViewModelProvider().notifier,
                                  )
                                  .refreshIncomingRequests(),
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  const Gap(12),
                  if (state.isLoadingRequests)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (state.hasRequestLoadError)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        children: [
                          Text(
                            t.friend.requestLoadFailed,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                          const Gap(12),
                          TextButton(
                            onPressed: () => ref
                                .read(
                                  friendAddViewModelProvider().notifier,
                                )
                                .refreshIncomingRequests(),
                            child: Text(t.friend.retryLoadRequests),
                          ),
                        ],
                      ),
                    )
                  else if (state.incomingRequests.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: Text(
                          t.friend.noIncomingRequests,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  else
                    ...state.incomingRequests.map((request) {
                      final isBusy =
                          state.isLoadingRequests ||
                          state.processingRequestIds.contains(request.id);
                      return Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              AppProfileImage(
                                imagePath: request.image,
                                radius: 24,
                              ),
                              const Gap(12),
                              Expanded(
                                child: Text(
                                  request.name.isEmpty
                                      ? t.friend.unknownUser
                                      : request.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const Gap(8),
                              TextButton(
                                onPressed: isBusy
                                    ? null
                                    : () => ref
                                          .read(
                                            friendAddViewModelProvider()
                                                .notifier,
                                          )
                                          .respondToRequest(
                                            context,
                                            requestId: request.id,
                                            accept: false,
                                          ),
                                child: Text(t.friend.decline),
                              ),
                              FilledButton(
                                onPressed: isBusy
                                    ? null
                                    : () => ref
                                          .read(
                                            friendAddViewModelProvider()
                                                .notifier,
                                          )
                                          .respondToRequest(
                                            context,
                                            requestId: request.id,
                                            accept: true,
                                          ),
                                child:
                                    state.processingRequestIds.contains(
                                      request.id,
                                    )
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Text(t.friend.accept),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
            AppProcessLoading(
              loading: loading,
              status: 'Loading...',
            ),
          ],
        ),
      ),
    );
  }
}
