import React from 'react'
import { StyleSheet, View } from 'react-native'
import { spacing, useTheme } from '../../theme'
import { ErrorState } from '../ui'
import { captureException } from '../../lib/monitoring'

type State = { error: Error | null }

function Fallback({ error, onRetry }: { error: Error; onRetry: () => void }) {
  const { colors } = useTheme()
  return (
    <View style={[styles.root, { backgroundColor: colors.background }]}>
      <ErrorState title="Something went wrong" error={error.message || 'We could not load this page right now.'} onRetry={onRetry} />
    </View>
  )
}

/** Ported from components/ui/ErrorBoundary + route-error pages ("Something went wrong", Try Again). */
export class ErrorBoundary extends React.Component<{ children: React.ReactNode }, State> {
  state: State = { error: null }
  static getDerivedStateFromError(error: Error): State { return { error } }
  componentDidCatch(error: Error, info: React.ErrorInfo) {
    console.error('App error boundary stack:', error.stack || error)
    captureException(error, { componentStack: info.componentStack })
  }
  render() {
    if (!this.state.error) return this.props.children
    return <Fallback error={this.state.error} onRetry={() => this.setState({ error: null })} />
  }
}

const styles = StyleSheet.create({ root: { flex: 1, justifyContent: 'center', padding: spacing.xxl } })
