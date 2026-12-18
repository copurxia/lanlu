interface HtmlRendererProps {
  html: string;
  class?: string;
  scrollable?: boolean;
  style?: Record<string, any>;
}

export function HtmlRenderer(props: HtmlRendererProps) {
  const containerClass = () => `html-content-container ${props.class ?? ''}`;
  const containerStyle = (): any => ({
    ...(props.scrollable ?? true
      ? {
          'overflow-y': 'auto',
          'max-height': '100%',
        }
      : undefined),
    ...(props.style ?? {}),
  });

  return (
    <div
      class={containerClass()}
      style={containerStyle()}
      // eslint-disable-next-line solid/no-innerhtml -- renders sanitized archive HTML descriptions
      innerHTML={props.html}
    />
  );
}
