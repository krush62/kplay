import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

// A modal progress indicator with a text, shown above the whole app while a long task runs.
// [label] can change while it is shown; [fallback] is shown while the label is null.
OverlayEntry createProgressOverlay({required final ValueListenable<String?> label, final String fallback = ""})
{
  return OverlayEntry(
    builder: (final BuildContext context) {
      return Stack(
        children: <Widget>[
          ModalBarrier(
            dismissible: false,
            color: Colors.black.withAlpha(100),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Material(
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const CircularProgressIndicator(),
                      const SizedBox(width: 20,),
                      ValueListenableBuilder<String?>(
                        valueListenable: label,
                        builder: (final BuildContext context, final String? text, final Widget? child)
                        {
                          return Text(text ?? fallback);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
