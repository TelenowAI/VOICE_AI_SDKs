/**
 * A small clinic app, to try the help on the screen on a real phone: a home screen, a form with a list to choose from and a
 * window that asks before it books, bookings behind a login. Your agent sees each of them and helps there.
 *
 * It uses no navigation library, so that nothing but our SDK has to be installed. The README of the SDK shows the same with
 * React Navigation. How to run it: README.md beside this file.
 */
import { useEffect, useState, type ReactNode } from 'react';
import { KeyboardAvoidingView, PermissionsAndroid, Platform, StyleSheet, View } from 'react-native';
import { TelenowCall } from '@telenow/react-native';
import {
  AgentHelp, AgentPart, AgentPrivate, AgentScreen, Button, FlatList, Modal, Pressable, ScrollView, Switch, Text, TextInput,
} from '@telenow/react-native/help';

/** Where `start-call.mjs` runs. From an iPhone: the address of your computer in your Wi-Fi, for example http://192.168.1.20:4000 */
const BACKEND = 'http://localhost:4000';

const DOCTORS = ['Dr Rao', 'Dr Iyer', 'Dr Khan'];
const VISITS = Array.from({ length: 60 }, (_, i) => ({ key: String(i + 1), title: `Visit ${i + 1}` }));

export default function App() {
  const [at, go] = useState('Home');
  const [loggedIn, setLoggedIn] = useState(false);
  const [booked, setBooked] = useState('');
  const [call, setCall] = useState<TelenowCall | null>(null);
  const [state, setState] = useState('');
  useEffect(() => () => call?.stop(), [call]);

  const start = async () => {
    try {
      if (Platform.OS === 'android') await PermissionsAndroid.request(PermissionsAndroid.PERMISSIONS.RECORD_AUDIO);
      const session = await (await fetch(BACKEND, { method: 'POST' })).json();
      const next = new TelenowCall({ session });
      next.onState = (now) => {
        setState(now);
        if (now === 'ended' || now === 'error') setCall(null);
      };
      setCall(next);
      await next.start();
    } catch (error) {
      setState(String(error));
    }
  };

  // What the user sees may be another screen than the one they asked for.
  const shown = at === 'My bookings' && !loggedIn ? 'Log in' : at;
  const screen = (name: string, it: ReactNode) => (
    <View key={name} style={[StyleSheet.absoluteFill, shown !== name && styles.away]}>
      <AgentScreen name={name} active={shown === name}>{it}</AgentScreen>
    </View>
  );
  return (
    <AgentHelp
      call={call}
      open={go}
      color="#e11d48"
      screens={[
        { name: 'Home' },
        { name: 'Book a visit', about: 'choose a doctor and a time' },
        { name: 'My bookings', about: 'your visits, and how to cancel one', login: !loggedIn },
      ]}
    >
      <KeyboardAvoidingView behavior={Platform.OS === 'ios' ? 'padding' : undefined} style={styles.app}>
        <View style={styles.app}>
          {screen('Home', (
            <View style={styles.screen}>
              <Text accessibilityRole="header" style={styles.title}>Lotus Clinic</Text>
              <Pressable style={styles.button} onPress={call ? () => call.stop() : start}>
                <Text style={styles.onButton}>{call ? 'End the call' : 'Talk to us'}</Text>
              </Pressable>
              <Text>{state}</Text>
            </View>
          ))}
          {screen('Book a visit', <Book onBooked={(doctor) => { setBooked(doctor); go('My bookings'); }} />)}
          {screen('My bookings', <Bookings booked={booked} />)}
          {screen('Log in', <Login onLogin={() => setLoggedIn(true)} />)}
        </View>
        <View style={styles.tabs}>
          {['Home', 'Book a visit', 'My bookings'].map((name) => (
            <Pressable key={name} accessibilityRole="tab" accessibilityState={{ selected: at === name }} style={styles.tab} onPress={() => go(name)}>
              <Text style={at === name && styles.chosen}>{name}</Text>
            </Pressable>
          ))}
        </View>
      </KeyboardAvoidingView>
    </AgentHelp>
  );
}

function Book({ onBooked }: { onBooked(doctor: string): void }) {
  const [name, setName] = useState('');
  const [phone, setPhone] = useState('');
  const [doctor, setDoctor] = useState('');
  const [remind, setRemind] = useState(false);
  const [asks, setAsks] = useState(false);
  const [error, setError] = useState('');
  const book = () => {
    setError(name && doctor ? '' : 'Please fill in your name and the doctor.');
    setAsks(!!name && !!doctor);
  };
  return (
    <ScrollView style={styles.app} contentContainerStyle={styles.form} keyboardShouldPersistTaps="handled">
      <Text accessibilityRole="header" style={styles.title}>Book a visit</Text>
      <TextInput style={styles.input} placeholder="Full name" aria-required value={name} onChangeText={setName} />
      {/* The app writes a number in its own way, and the agent hears how. */}
      <TextInput style={styles.input} placeholder="Phone" keyboardType="number-pad" value={phone} onChangeText={(text) => setPhone(text.replace(/\D/g, '').replace(/^(\d{5})(\d+)$/, '$1 $2'))} />
      {/* This one keeps its text to itself. */}
      <TextInput style={styles.input} placeholder="Anything we should know?" />
      <AgentPart label="Doctor" options={DOCTORS} value={doctor} required onChoose={setDoctor}>
        <View style={styles.row}>
          {DOCTORS.map((one) => <Text key={one} style={[styles.choice, one === doctor && styles.chosenChoice]} onPress={() => setDoctor(one)}>{one}</Text>)}
        </View>
      </AgentPart>
      <View style={styles.row}>
        <Switch accessibilityLabel="Remind me by SMS" value={remind} onValueChange={setRemind} />
        <Text>Remind me by SMS</Text>
      </View>
      {/* The agent points at it, and only the user fills it in. */}
      <TextInput style={styles.input} placeholder="Card number" keyboardType="number-pad" />
      <View style={styles.long}><Text>How we work. This part is long, so that the button below is out of sight.</Text></View>
      {!!error && <Text accessibilityRole="alert" style={styles.wrong}>{error}</Text>}
      <Pressable style={styles.button} onPress={book}><Text style={styles.onButton}>Book</Text></Pressable>
      <Modal visible={asks} transparent animationType="fade" onRequestClose={() => setAsks(false)}>
        <View style={styles.behind}>
          <View style={styles.window}>
            <Text accessibilityRole="header">{`Book with ${doctor}?`}</Text>
            <Button title="Yes, book it" onPress={() => { setAsks(false); onBooked(doctor); }} />
            <Button title="Not yet" onPress={() => setAsks(false)} />
          </View>
        </View>
      </Modal>
    </ScrollView>
  );
}

function Login({ onLogin }: { onLogin(): void }) {
  return (
    <View style={styles.screen}>
      <Text accessibilityRole="header" style={styles.title}>Log in</Text>
      <TextInput style={styles.input} placeholder="Email" autoCapitalize="none" keyboardType="email-address" />
      <TextInput style={styles.input} placeholder="Password" secureTextEntry />
      <Button title="Log in" onPress={onLogin} />
    </View>
  );
}

function Bookings({ booked }: { booked: string }) {
  const [cancelled, setCancelled] = useState<string[]>([]);
  return (
    <View style={styles.screen}>
      <Text accessibilityRole="header" style={styles.title}>My bookings</Text>
      {/* The agent does not know that this is here. */}
      <AgentPrivate><Pressable onPress={() => undefined}><Text>Blood group: B+</Text></Pressable></AgentPrivate>
      {!!booked && <Text accessibilityLiveRegion="polite">{`Booked with ${booked}`}</Text>}
      <FlatList
        style={styles.app}
        data={VISITS.filter((one) => !cancelled.includes(one.key))}
        renderItem={({ item }) => (
          <Pressable style={styles.visit} accessibilityLabel={`Cancel ${item.title}`} onPress={() => setCancelled((all) => [...all, item.key])}>
            <Text>{item.title}</Text>
          </Pressable>
        )}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  app: { flex: 1, backgroundColor: '#fff' },
  away: { display: 'none' },
  screen: { flex: 1, padding: 16, paddingTop: 60, gap: 10, backgroundColor: '#fff' },
  form: { padding: 16, paddingTop: 60, gap: 10 },
  title: { fontSize: 26, fontWeight: '700' },
  input: { borderWidth: 1, borderColor: '#888', borderRadius: 8, padding: 12, color: '#111' },
  row: { flexDirection: 'row', gap: 8, alignItems: 'center' },
  choice: { padding: 10, borderWidth: 1, borderColor: '#ccc' },
  chosenChoice: { borderColor: '#0f766e', borderWidth: 2 },
  long: { height: 900, padding: 10, backgroundColor: '#f8fafc' },
  wrong: { color: '#b91c1c' },
  button: { backgroundColor: '#0f766e', padding: 14, borderRadius: 8, alignItems: 'center' },
  onButton: { color: '#fff', fontWeight: '600' },
  behind: { flex: 1, justifyContent: 'center', backgroundColor: '#0006' },
  window: { backgroundColor: '#fff', margin: 24, padding: 20, gap: 12 },
  visit: { padding: 16 },
  tabs: { flexDirection: 'row', borderTopWidth: 1, borderColor: '#ddd', backgroundColor: '#fff' },
  tab: { flex: 1, padding: 14, alignItems: 'center' },
  chosen: { fontWeight: '700' },
});
