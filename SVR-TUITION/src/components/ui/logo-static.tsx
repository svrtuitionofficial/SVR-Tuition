import Image from 'next/image'
import { cn } from '@/lib/utils'

interface LogoStaticProps {
  className?: string
  size?: 'sm' | 'md' | 'lg' | 'xl'
  showText?: boolean
  variant?: 'light' | 'dark' | 'default'
}

export function LogoStatic({
  className,
  size = 'md',
  showText = true,
  variant = 'default'
}: LogoStaticProps) {
  const prioritizeImage = size === 'lg' || size === 'xl'
  const sizes = {
    sm: { icon: 32, text: 'text-lg', subtext: 'text-[10px]' },
    md: { icon: 48, text: 'text-xl', subtext: 'text-[12px]' },
    lg: { icon: 96, text: 'text-4xl', subtext: 'text-[16px]' },
    xl: { icon: 128, text: 'text-5xl', subtext: 'text-[18px]' },
  }

  const currentSize = sizes[size]
  const textVariants = {
    default: {
      primary: 'text-slate-900 dark:text-white',
      accent: 'text-blue-600 dark:text-blue-400',
      subtext: 'text-slate-500 dark:text-slate-400',
    },
    light: {
      primary: 'text-slate-900 dark:text-white',
      accent: 'text-blue-600 dark:text-cyan-400',
      subtext: 'text-slate-500 dark:text-slate-400',
    },
    dark: {
      primary: 'text-white',
      accent: 'text-cyan-300',
      subtext: 'text-slate-300/80',
    },
  }

  const tone = textVariants[variant]

  return (
    <div className={cn('flex items-center gap-3 select-none', className)}>
      <div className="relative transition-transform duration-200 ease-out hover:-translate-y-0.5">
        <div className="absolute inset-0 rounded-2xl bg-cyan-500/20 blur-xl" />
        <Image
          src="/svr-logo.jpeg"
          alt="SVR Tuition logo"
          width={currentSize.icon}
          height={currentSize.icon}
          priority={prioritizeImage}
          loading={prioritizeImage ? 'eager' : 'lazy'}
          fetchPriority={prioritizeImage ? 'high' : 'low'}
          decoding="async"
          className={cn(
            'relative rounded-2xl border border-white/30 object-cover shadow-lg',
            'dark:border-white/10'
          )}
        />
      </div>

      {showText && (
        <div className="flex flex-col">
          <div className="flex items-center gap-1">
            <span className={cn(
              'font-display font-black tracking-tight capitalize',
              tone.primary,
              currentSize.text
            )}>
              SVR
            </span>
            <span className={cn(
              'font-display font-medium capitalize',
              tone.accent,
              currentSize.text
            )}>
              Tuition
            </span>
          </div>
          {size !== 'sm' && (
            <p
              className={cn(
                'font-medium tracking-[0.2em] uppercase -mt-1',
                tone.subtext,
                currentSize.subtext
              )}
            >
              Excellence in Education
            </p>
          )}
        </div>
      )}
    </div>
  )
}
