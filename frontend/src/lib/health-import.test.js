import { describe, expect, it } from 'vitest'
import { deletedImports, healthSet, healthWorkoutId, healthWorkoutName, planHealthImport } from './health-import.js'
import { setsDone, workoutDay } from './history.js'

const T0 = new Date('2026-10-17T07:30:00').getTime()
const ride = { id: 'A1B2-RIDE', activity: 'cycling', indoor: false, start: T0, end: T0 + 3600e3, duration: 3600, distance: 30000, energy: 700, source: 'Workout' }

describe('healthWorkoutName', () => {
  it('uses Apple\'s names, indoor and outdoor apart', () => {
    expect(healthWorkoutName(ride)).toBe('Outdoor Cycle')
    expect(healthWorkoutName({ activity: 'cycling', indoor: true })).toBe('Indoor Cycle')
    expect(healthWorkoutName({ activity: 'running', indoor: true })).toBe('Indoor Run')
    expect(healthWorkoutName({ activity: 'yoga' })).toBe('Yoga')
    expect(healthWorkoutName({ activity: 'hiit' })).toBe('HIIT')
  })
  it('tells a pool swim from open water', () => {
    expect(healthWorkoutName({ activity: 'swimming', swim: 'pool' })).toBe('Pool Swim')
    expect(healthWorkoutName({ activity: 'swimming', swim: 'open-water' })).toBe('Open Water Swim')
    expect(healthWorkoutName({ activity: 'something-new' })).toBe('Other Workout')
  })
})

describe('healthSet', () => {
  it('is the duration, and the average speed in km/h when there is a distance', () => {
    expect(healthSet(ride)).toEqual({ min: 60, speed: 30, done: true, at: ride.end })
  })
  it('has no speed without a distance (yoga, HIIT)', () => {
    const s = healthSet({ ...ride, activity: 'yoga', distance: 0, duration: 2700 })
    expect(s).toEqual({ min: 45, done: true, at: ride.end })
  })
})

describe('planHealthImport', () => {
  it('adds a workout openGym counts like any other, with a cardio exercise made for it', () => {
    const plan = planHealthImport({ workouts: [], customEx: [] }, [ride])
    expect(plan.customEx).toHaveLength(1)
    expect(plan.customEx[0]).toMatchObject({ n: 'Outdoor Cycle', bp: 'cardio', custom: true })
    const [w] = plan.workouts
    expect(w).toMatchObject({ name: 'Outdoor Cycle', start: ride.start, end: ride.end, d: '2026-10-17', source: { kind: 'apple-health', id: 'A1B2-RIDE', app: 'Workout', kcal: 700, meters: 30000 } })
    expect(w.entries).toEqual([{ id: plan.customEx[0].id, sets: [{ min: 60, speed: 30, done: true, at: ride.end }], topW: null }])
    // The history's own readers take it as a workout with one set done, on its day.
    expect(workoutDay(w)).toBe('2026-10-17')
    expect(setsDone(w)).toBe(1)
  })

  it('reuses the exercise for the same activity, and one the user already made by that name', () => {
    const two = planHealthImport({ workouts: [], customEx: [] }, [ride, { ...ride, id: 'OTHER', start: T0 + 864e5, end: T0 + 864e5 + 1800e3, duration: 1800 }])
    expect(two.customEx).toHaveLength(1)
    expect(two.workouts.map(w => w.entries[0].id)).toEqual([two.customEx[0].id, two.customEx[0].id])
    const mine = { id: 'cMINE', n: 'outdoor cycle', bp: 'cardio', custom: true }
    const reuse = planHealthImport({ workouts: [], customEx: [mine] }, [ride])
    expect(reuse.customEx).toEqual([])
    expect(reuse.workouts[0].entries[0].id).toBe('cMINE')
  })

  it('adds nothing twice, nothing deleted after an import, and nothing under a minute', () => {
    const first = planHealthImport({ workouts: [], customEx: [] }, [ride])
    expect(planHealthImport({ workouts: first.workouts, customEx: first.customEx }, [ride]).workouts).toEqual([])
    expect(planHealthImport({ workouts: [], customEx: [] }, [ride], { dismissed: ['A1B2-RIDE'] }).workouts).toEqual([])
    const blip = { ...ride, id: 'BLIP', end: ride.start + 30e3, duration: 30 }
    expect(planHealthImport({ workouts: [], customEx: [] }, [blip]).workouts).toEqual([])
  })

  it('gives the same id on every phone, so two imports of one workout merge', () => {
    expect(healthWorkoutId(ride)).toBe(healthWorkoutId({ ...ride }))
    expect(healthWorkoutId(ride)).not.toBe(healthWorkoutId({ ...ride, id: 'X' }))
  })
})

describe('deletedImports', () => {
  it('names the imported workouts the user has since deleted', () => {
    const S = { workouts: [{ id: 'w1', source: { kind: 'apple-health', id: 'KEEP' } }] }
    expect(deletedImports(S, ['KEEP', 'GONE'])).toEqual(['GONE'])
  })
})
