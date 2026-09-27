import { useWindowDimensions } from 'react-native'

/**
 * Responsive breakpoints from the live window (responds to fold/unfold and split-screen, unlike
 * `Dimensions.get`). Widths are dp: 320 = iPhone SE / small Androids, 600+ = tablets and unfolded foldables.
 */
export function useLayout() {
  const { width, height } = useWindowDimensions()
  const isSmall = width < 360
  const isTablet = Math.min(width, height) >= 600
  const isWide = width >= 900
  return {
    width,
    height,
    isSmall,
    isTablet,
    isWide,
    /** Tile/card columns for grids: 1 on phones, 2 on tablets, 3 on landscape tablets / desktops. */
    columns: isWide ? 3 : isTablet ? 2 : 1,
    /** Two-up stat tiles collapse to one column only on very narrow phones. */
    tileColumns: isSmall ? 1 : isWide ? 4 : isTablet ? 3 : 2,
    /** Readable line length on tablets; undefined = edge to edge on phones. */
    contentMaxWidth: isTablet ? 760 : undefined,
    gutter: isSmall ? 12 : 16,
  }
}
