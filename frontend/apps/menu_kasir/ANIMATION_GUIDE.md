# RAKA POS Phase 6 - Animation Implementation Guide

## Overview

This document outlines the animation patterns implemented across the RAKA POS menu_kasir application for Phase 6 redesign. The animations enhance user experience with smooth transitions, visual hierarchy, and tactile feedback.

## Animation Architecture

### 1. Core Animation Patterns

#### ScaleTransition (Card Tap Feedback)
**Purpose:** Provides visual feedback when users interact with interactive elements
**Usage:** List items, menu cards, branch/user cards
**Implementation:**
```dart
late AnimationController _scaleController;
late Animation<double> _scaleAnimation;

@override
void initState() {
  super.initState();
  _scaleController = AnimationController(
    duration: const Duration(milliseconds: 300),
    vsync: this,
  );
  _scaleAnimation = Tween<double>(begin: 1.0, end: 0.98).animate(
    CurvedAnimation(parent: _scaleController, curve: Curves.easeOut),
  );
}

// In GestureDetector:
GestureDetector(
  onTapDown: (_) => _scaleController.forward(),
  onTapUp: (_) {
    _scaleController.reverse();
    onTap();
  },
  onTapCancel: () => _scaleController.reverse(),
  child: ScaleTransition(scale: _scaleAnimation, child: widget),
)
```

**Screens:** stok_list_screen, stok_incoming_screen, stok_outgoing_screen, branch_management_screen, user_management_screen, stock cards

#### SlideTransition (Menu Navigation)
**Purpose:** Directional entry/exit animations for menu items and settings sections
**Usage:** Menu items sliding from left, settings sections sliding in on load
**Implementation:**
```dart
SlideTransition(
  position: Tween<Offset>(begin: const Offset(-1, 0), end: Offset.zero)
    .animate(CurvedAnimation(parent: controller, curve: Curves.easeOut)),
  child: child,
)
```

**Screens:** home_screen (admin/stock menu items), admin_settings_screen (5 settings sections)

#### SizeTransition + FadeTransition (Expandable Items)
**Purpose:** Smooth expand/collapse animations for collapsible list items
**Usage:** Stocktake item details, collapsible cards
**Implementation:**
```dart
SizeTransition(
  sizeFactor: expandAnimation,
  child: FadeTransition(
    opacity: expandAnimation,
    child: expandedContent,
  ),
)
```

**Screens:** stok_stocktake_screen (expandable item details)

#### Staggered Animations (Sequential Item Appearance)
**Purpose:** Creates sequential visual flow as items appear
**Delay:** Typically 80-100ms between items
**Implementation:**
```dart
for (int i = 0; i < controllers.length; i++) {
  Future.delayed(Duration(milliseconds: i * 100), () {
    if (mounted) {
      controllers[i].forward();
    }
  });
}
```

**Screens:** 
- home_screen: 7 main menu cards (100ms spacing)
- admin_dashboard_screen: 6 stat cards (100ms spacing)
- stok_stocktake_screen: list items (80ms spacing)
- admin_settings_screen: 5 settings sections (80ms spacing)

### 2. Animation Curves

| Curve | Usage | Duration |
|-------|-------|----------|
| `Curves.elasticOut` | Menu cards entry (premium feel) | 600ms |
| `Curves.easeOut` | Scale/slide transitions | 300-500ms |
| `Curves.easeOut` | Menu item taps | 300ms |
| `Curves.easeOut` | TabBar transitions | 300ms |

### 3. Animation Timings

| Element | Duration | Type | Purpose |
|---------|----------|------|---------|
| Main menu cards | 600ms | ScaleTransition + elasticOut | Entrance animation |
| Menu item taps | 300ms | ScaleTransition | Tap feedback |
| Tab transitions | 300ms | Custom indicator | Tab selection |
| Settings sections | 400ms | SlideTransition + FadeTransition | Page load |
| Expandable items | 300ms | SizeTransition + FadeTransition | Detail reveal |
| Admin cards (staggered) | 600ms + 100ms × index | ScaleTransition | Staggered entrance |

## Screen-by-Screen Implementation

### Home Screen (`home_screen.dart`)

**Animations:**
- Welcome banner: ScaleTransition + SlideTransition (600ms, elasticOut)
- Main menu grid: Staggered ScaleTransition (100ms intervals)
- Menu taps: Scale + haptic feedback (300ms)
- Back buttons: Light haptic on tap

**Key Features:**
- 7 interactive menu cards with elasticOut curve
- Staggered entry creates sequential visual hierarchy
- Haptic feedback on main menu taps (mediumTap)
- Smooth submenu transitions via AnimatedCrossFade (300ms)

### Stock Screens (5 screens)

#### 1. `stok_list_screen.dart`
- **Cards:** ScaleTransition on tap (0.98 scale)
- **Feedback:** Light haptic + navigation
- **Pattern:** Individual card animations

#### 2. `stok_incoming_screen.dart`
- **IncomingStockCard:** ScaleTransition with tap detection
- **Animation:** 300ms easeOut curve
- **Feedback:** Scale-down effect on press

#### 3. `stok_outgoing_screen.dart`
- **OutgoingStockCard:** ScaleTransition identical to IncomingStockCard
- **Progress bars:** LinearProgressIndicator (no animation, static)
- **Status badges:** Static colors with opacity

#### 4. `stok_stocktake_screen.dart`
- **Expandable items:** SizeTransition + FadeTransition (300ms)
- **List items:** Staggered entry (80ms intervals)
- **Animation trigger:** Tap to expand/collapse
- **Details:** Smooth size and fade on reveal

#### 5. `stok_reports_screen.dart`
- **TabBar:** Enhanced visual indicator (rounded corners, opacity)
- **Tab switching:** Smooth transition between content
- **Styling:** Improved tab appearance with Material 3 design

### Admin Screens (4 screens)

#### 1. `admin_dashboard_screen.dart`
- **Stat cards:** 6 cards with staggered ScaleTransition
- **Stagger spacing:** 100ms between cards
- **Animation:** 600ms duration, elasticOut curve
- **Pattern:** Creates cascading entrance effect

#### 2. `branch_management_screen.dart`
- **Branch cards:** ScaleTransition on tap
- **Interactive:** Tap-down/up detection
- **Animation:** 300ms easeOut scale (1.0 → 0.98)
- **Navigation:** Triggers detail bottom sheet

#### 3. `admin_settings_screen.dart`
- **Settings sections:** 5 sections with SlideTransition + FadeTransition
- **Stagger spacing:** 80ms between sections
- **Entry direction:** Left to right slide
- **Duration:** 400ms per section
- **Pattern:** Sequential section appearance on page load

#### 4. `user_management_screen.dart`
- **User cards:** ScaleTransition on tap
- **Tap feedback:** Scale (1.0 → 0.98) on press/release
- **Animation:** 300ms easeOut
- **Accessibility:** Works well with Windows 10/11

## Haptics Service

### `haptics_service.dart`

Static methods for platform-aware haptic feedback:

```dart
// Light feedback for subtle interactions (menu items, back buttons)
await HapticsService.lightTap();

// Medium feedback for card taps (main menu, stock cards)
await HapticsService.mediumTap();

// Heavy feedback for important actions
await HapticsService.heavyTap();

// Selection feedback for navigation changes
await HapticsService.selection();

// Success pattern (two quick taps)
await HapticsService.success();

// Error pattern (one strong tap)
await HapticsService.error();
```

**Error Handling:** All methods include try-catch blocks for graceful fallback on platforms without haptics support (Windows desktop returns silently).

## Integration Points

### Animation Controller Lifecycle

**Best Practices:**
1. Initialize controllers in `initState()`
2. Always dispose controllers in `dispose()` method
3. Check `mounted` before calling controller methods in async callbacks
4. Use `vsync: this` for SingleTickerProviderStateMixin or TickerProviderStateMixin

### Staggered Animation Pattern

```dart
for (int i = 0; i < _controllers.length; i++) {
  Future.delayed(Duration(milliseconds: i * 100), () {
    if (mounted) {
      _controllers[i].forward();
    }
  });
}
```

### Tap Feedback Pattern

```dart
GestureDetector(
  onTapDown: (_) => _controller.forward(),
  onTapUp: (_) {
    _controller.reverse();
    widget.onTap();
  },
  onTapCancel: () => _controller.reverse(),
  child: ScaleTransition(scale: _animation, child: widget),
)
```

## Performance Considerations

### Animation Optimization

1. **Duration:** Keep animations under 500ms for responsive feel
2. **Curve:** Use easeOut/elasticOut for smooth motion
3. **Disposal:** Always dispose controllers to prevent memory leaks
4. **Stagger spacing:** 80-100ms between sequential animations
5. **Scale range:** Use 1.0 → 0.98 for subtle, professional feedback

### Memory Management

- Each animation controller consumes resources
- Dispose in exact same number as created
- Use `late` keyword with proper initialization
- Check `mounted` in async callbacks before state changes

## Testing Animation Quality

### Visual Checklist

- [ ] Animations are smooth (60 FPS target)
- [ ] Staggered items appear sequentially without jank
- [ ] Tap feedback provides immediate visual response
- [ ] Expandable items expand/collapse smoothly
- [ ] No animation stuttering or frame drops
- [ ] Navigation transitions are fluid

### Device Testing

**Tested Platforms:**
- Windows 10/11 (flutter run -d windows)
- Flutter web (if applicable)

**Performance Targets:**
- All animations: 60 FPS minimum
- Staggered sequences: No frame drops
- Tap feedback: < 16ms response time

## Future Enhancements

1. **Hero Animations:** For detail screen transitions
2. **Shared Element Transitions:** Between cards and detail views
3. **Parallax Effects:** On scroll in list views
4. **Lottie Animations:** For complex motion graphics
5. **Gesture-Based Animations:** Swipe-to-dismiss, drag-to-reorder
6. **Theme-Based Curves:** Customize animation curves per theme

## Implementation Checklist

### When Adding New Animated Elements

- [ ] Choose appropriate animation type (Scale/Slide/Fade/Size)
- [ ] Create AnimationController in `initState()`
- [ ] Define Animation with appropriate curve
- [ ] Implement dispose() to clean up controller
- [ ] Add stagger delay if in list (index * 80/100ms)
- [ ] Include haptic feedback if interactive
- [ ] Test on target platforms (Windows, web)
- [ ] Verify no animation jank or stuttering
- [ ] Document animation pattern and usage
- [ ] Add comments explaining animation purpose

## Code Examples

### Example 1: Card with Tap Feedback

```dart
class AnimatedCard extends StatefulWidget {
  final VoidCallback onTap;
  
  const AnimatedCard({required this.onTap});

  @override
  State<AnimatedCard> createState() => _AnimatedCardState();
}

class _AnimatedCardState extends State<AnimatedCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 0.98)
        .animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => _controller.forward(),
      onTapUp: (_) {
        _controller.reverse();
        HapticsService.lightTap();
        widget.onTap();
      },
      onTapCancel: () => _controller.reverse(),
      child: ScaleTransition(
        scale: _scaleAnimation,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text('Tap me!'),
          ),
        ),
      ),
    );
  }
}
```

### Example 2: Staggered List Animation

```dart
class StaggeredList extends StatefulWidget {
  final List<String> items;

  const StaggeredList({required this.items});

  @override
  State<StaggeredList> createState() => _StaggeredListState();
}

class _StaggeredListState extends State<StaggeredList>
    with TickerProviderStateMixin {
  late List<AnimationController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = List.generate(
      widget.items.length,
      (index) => AnimationController(
        duration: const Duration(milliseconds: 500),
        vsync: this,
      ),
    );

    for (int i = 0; i < _controllers.length; i++) {
      Future.delayed(Duration(milliseconds: i * 100), () {
        if (mounted) {
          _controllers[i].forward();
        }
      });
    }
  }

  @override
  void dispose() {
    for (var controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: widget.items.length,
      itemBuilder: (context, index) {
        return ScaleTransition(
          scale: Tween<double>(begin: 0.5, end: 1.0)
              .animate(_controllers[index]),
          child: ListTile(
            title: Text(widget.items[index]),
          ),
        );
      },
    );
  }
}
```

## References

- [Flutter Animation Documentation](https://flutter.dev/docs/development/ui/animations)
- [Curves Class](https://api.flutter.dev/flutter/animation/Curves-class.html)
- [Animation Widgets](https://flutter.dev/docs/development/ui/widgets/animation)
- Material Design 3 Motion Guidelines

## Support & Questions

For questions about animation implementation:
1. Check this guide first
2. Review existing screen implementations
3. Test on actual device/platform
4. Refer to Flutter animation documentation

---

**Document Version:** 1.0  
**Last Updated:** November 2026  
**Author:** RAKA POS Phase 6 Team  
**Status:** Complete - Phase 6 Animation Redesign
