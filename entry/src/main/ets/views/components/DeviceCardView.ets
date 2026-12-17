// Native device card (ArkUI).
@Component
export struct DeviceCardView {
  @Prop name: string = '';
  @Prop subtitle: string = '';
  @Prop online: boolean = true;
  @Prop showPower: boolean = false;
  @Prop hasState: boolean = false;
  @Prop powerState: boolean = false;
  @Prop busy: boolean = false;
  onToggle: () => void = () => {
  };
  onOpen: () => void = () => {
  };

  private buttonBg(): string {
    if (!this.online) {
      return '#F1F5F9';
    }
    if (this.hasState && this.powerState) {
      return '#00CC92';
    }
    return '#E2E8F0';
  }

  private buttonInk(): string {
    if (!this.online) {
      return '#CBD5E1';
    }
    if (this.hasState && this.powerState) {
      return '#FFFFFF';
    }
    return '#64748B';
  }

  private buttonText(): string {
    if (!this.hasState) {
      return '—';
    }
    return this.powerState ? '开' : '关';
  }

  build() {
    Row({ space: 10 }) {
      Column({ space: 5 }) {
        Text(this.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.online ? '#0F172A' : '#94A3B8')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.subtitle)
          .fontSize(12)
          .fontColor(this.online ? '#64748B' : '#CBD5E1')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        this.onOpen();
      })

      if (this.showPower) {
        Button({ type: ButtonType.Circle, stateEffect: this.online && !this.busy }) {
          if (this.busy) {
            LoadingProgress()
              .width(18)
              .height(18)
              .color('#64748B')
          } else {
            Text(this.buttonText())
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.buttonInk())
          }
        }
        .width(38)
        .height(38)
        .backgroundColor(this.buttonBg())
        .enabled(this.online && !this.busy)
        .onClick(() => {
          this.onToggle();
        })
      }
    }
    .width('100%')
    .height(88)
    .padding({ left: 14, right: 12, top: 10, bottom: 10 })
    .backgroundColor(this.online ? '#FFFFFF' : '#F1F5F9')
    .borderRadius(16)
    .border({ width: 1, color: this.online ? '#E2E8F0' : '#E2E8F0' })
  }
}
