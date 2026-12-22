# Spaces tab order regression check

Open Settings → Spaces → Tab order. Record the initial order so it can be restored.

1. Drag the first card two slots right. Hold it exactly over the target until the other cards stop moving. Release. Every card should remain in place as the highlight disappears.
2. Drag the same card left past the halfway point between slots and release before reaching the slot center. It should travel only the remaining distance to the new center. Neighboring cards should stay in their preview positions.
3. Drag less than half a slot and release. The card should return to its original slot once, with no order change.
4. Cancel a drag by pressing Escape if supported by the host. After cancellation, check that no offset or highlight remains and the next drag starts at the pointer.
5. Move a card with the arrow buttons. Check that each click moves it one slot with a single animation. Reopen Settings and verify the order persists. Restore the initial order.
