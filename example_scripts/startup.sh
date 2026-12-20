#!/bin/bash

echo "Starting application"
pgrep -f flutter-pi > /dev/null || flutter-pi --release ~/kplay/flutter_assets/
echo "finished application"

exit 0
