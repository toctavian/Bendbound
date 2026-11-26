import { AppRegistry } from 'react-native';
import { AppProvider } from '@/state/AppProvider';
import { useCarPlay } from '@/hooks/useCarPlay';

function VehicleBridge() {
  useCarPlay();
  return null;
}
function AndroidAutoRoot() {
  return <AppProvider><VehicleBridge /></AppProvider>;
}
AppRegistry.registerComponent('BendboundAndroidAuto', () => AndroidAutoRoot);
