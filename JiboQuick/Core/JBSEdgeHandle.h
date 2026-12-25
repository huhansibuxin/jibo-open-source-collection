#ifndef JBS_EDGE_HANDLE_H
#define JBS_EDGE_HANDLE_H  /* 复用 JiboSplit 0.9.0 的短柄夹取策略，保证两个插件的拖动手感一致 */

#include <math.h>

/* Shared policy for the edge-callout affordance. Units are UIKit points. */
static inline int JBSEdgeRightDefault(void) { return 1; }
static inline int JBSEdgeSwipeDefault(void) { return 1; }
static inline double JBSEdgeLength(double preference) {
    if (!isfinite(preference)) preference = 140.0;
    if (preference < 24.0) return 24.0;   /* 1.3.31：60 起步仍然嫌长，放开到 24 */
    if (preference > 220.0) return 220.0;
    return preference;
}
static inline double JBSEdgeCenter(double proposed, double height,
                                   double safeTop, double safeBottom,
                                   double handleHeight) {
    if (!isfinite(height) || height < 1.0) return 0.0;
    if (!isfinite(safeTop) || safeTop < 0.0) safeTop = 0.0;
    if (!isfinite(safeBottom) || safeBottom < 0.0) safeBottom = 0.0;
    if (!isfinite(handleHeight) || handleHeight < 0.0) handleHeight = 0.0;
    safeTop = fmin(safeTop, height);
    safeBottom = fmin(safeBottom, height - safeTop);
    double margin = fmin(12.0, fmax(0.0, (height-safeTop-safeBottom-handleHeight)*0.5));
    double low = safeTop + handleHeight*0.5 + margin;
    double high = height - safeBottom - handleHeight*0.5 - margin;
    if (low > high) low = high = (safeTop + height - safeBottom)*0.5;
    if (!isfinite(proposed)) proposed = (safeTop + height-safeBottom)*0.46 + safeTop*0.04;
    if (proposed < low) return low;
    if (proposed > high) return high;
    return proposed;
}
#endif