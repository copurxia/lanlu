
import { omit } from 'solid-js';
export type RawImageProps = Record<string, any>;

export const RawImage = (props: RawImageProps) => {
  const rest = omit(props, 'alt');
  return <img alt={props.alt ?? ''} {...rest} />;
};
