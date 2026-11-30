// ignore_for_file: library_private_types_in_public_api

import 'package:mobx/mobx.dart';
import 'package:anikumo/pages/player/controller/player_aspect_ratio.dart';

part 'player_panel_controller.g.dart';

class PlayerPanelController = _PlayerPanelController
    with _$PlayerPanelController;

abstract class _PlayerPanelController with Store {
  /// 视频比例
  @observable
  PlayerAspectRatio aspectRatioMode = PlayerAspectRatio.automatic;

  // 视频亮度
  @observable
  double brightness = 0;

  // 播放器界面控制
  @observable
  bool lockPanel = false;

  /// Batch 277 (#4): accidental-touch lock. Unlike
  /// [lockPanel] (which pins the control layer open), this
  /// swallows every touch on the player surface until the
  /// user long-presses the unlock chip.
  @observable
  bool touchLocked = false;

  /// Batch 285 (#5): audio-only mode. Session state —
  /// deliberately NOT cleared by [reset] or by episode
  /// inits, so the mode survives episode/road switches
  /// within this player page; a fresh page starts in
  /// video mode.
  @observable
  bool audioMode = false;

  /// Batch 285 (#13): eye-care warm filter strength
  /// (0 off – 3 strong), mirrored from the persisted
  /// eyeCareLevel setting at controller init and
  /// written back by the panel's quick submenu.
  @observable
  int eyeCareLevel = 0;
  @observable
  bool showVideoController = true;
  @observable
  bool showSeekTime = false;
  @observable
  bool seekCancelPending = false;
  @observable
  bool showBrightness = false;
  @observable
  bool showVolume = false;
  @observable
  bool showPlaySpeed = false;
  @observable
  bool brightnessSeeking = false;
  @observable
  bool volumeSeeking = false;
  int seekDirection = 0;
  @observable
  bool canHidePlayerPanel = true;

  @action
  void reset() {
    lockPanel = false;
    touchLocked = false;
    showVideoController = true;
    showSeekTime = false;
    seekCancelPending = false;
    showBrightness = false;
    showVolume = false;
    showPlaySpeed = false;
    brightnessSeeking = false;
    volumeSeeking = false;
    seekDirection = 0;
    canHidePlayerPanel = true;
  }
}
