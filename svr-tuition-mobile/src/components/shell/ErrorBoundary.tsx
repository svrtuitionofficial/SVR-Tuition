import React from 'react'
import { StyleSheet, View } from 'react-native'
import { AlertTriangle } from 'lucide-react-native'
import { palette, spacing } from '../../theme'
import { Button, Text } from '../ui'

type State = { error: Error | null }

/** Ported from components/ui/ErrorBoundary + route-error pages ("Something went wrong", Try Again). */
export class ErrorBoundary extends React.Component<{ children: React.ReactNode }, State> {
  state: State = { error: null }
  static getDerivedStateFromError(error: Error): State { return { error } }
  componentDidCatch(error: Error) { console.error('App error boundary stack:', error.stack || error) }
  render() {
    if (!this.state.error) return this.props.children
    return (
      <View style={styles.root}>
        <AlertTriangle size={40} color={palette.rose[500]} />
        <Text variant="title" style={{ marginTop: spacing.lg, color: '#0f172a' }}>Something went wrong</Text>
        <Text variant="caption" style={{ textAlign: 'center', color: '#475569', marginTop: spacing.sm }}>{this.state.error.message || 'We could not load this page right now.'}</Text>
        <Button title="Try Again" onPress={() => this.setState({ error: null })} style={{ marginTop: spacing.xl }} />
      </View>
    )
  }
}

const styles = StyleSheet.create({ root: { flex: 1, alignItems: 'center', justifyContent: 'center', padding: spacing.xxl, backgroundColor: '#f8fafc' } })
