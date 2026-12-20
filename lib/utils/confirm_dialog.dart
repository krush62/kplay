import 'package:flutter/material.dart';

// Asks before an action that can't be undone, with large buttons for the touchscreen.
// Returns true only if the user tapped the check mark; tapping outside the dialog cancels.
Future<bool> showConfirmDialog({required final BuildContext context, required final String question, final String? details}) async
{
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (final BuildContext context)
    {
      return Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(question, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium!.copyWith(color: Theme.of(context).colorScheme.errorContainer)),
              if (details != null) ...<Widget>[
                const SizedBox(height: 8,),
                Text(details, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              ],
              const SizedBox(height: 16,),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox(
                    width: 128,
                    height: 64,
                    child: IconButton.filledTonal(onPressed: () {Navigator.of(context).pop(false);}, icon: const Icon(Icons.cancel, size: 48,)),
                  ),
                  const SizedBox(width: 32,),
                  SizedBox(
                    width: 128,
                    height: 64,
                    child: IconButton.filledTonal(onPressed: () {Navigator.of(context).pop(true);}, icon: const Icon(Icons.check, size: 48,)),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
  return confirmed ?? false;
}
