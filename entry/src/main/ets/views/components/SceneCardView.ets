// Native manual-scene card (ArkUI).
@Component
export struct SceneCardView {
  @Prop name: string = '';
  @Prop homeName: string = '';
  @Prop busy: boolean = false;
  onRun: () => void = () => {
  };

  build() {
    Row({ space: 10 }) {
      Column({ space: 5 }) {
        Text(this.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor('#0F172A')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.homeName.length > 0 ? this.homeName : '手动场景')
          .fontSize(12)
          .fontColor('#64748B')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Button({ type: ButtonType.Circle, stateEffect: !this.busy }) {
        if (this.busy) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color('#FFFFFF')
        } else {
          Text('执行')
            .fontSize(12)
            .fontColor('#FFFFFF')
        }
      }
      .width(46)
      .height(46)
      .backgroundColor(this.busy ? '#94A3B8' : '#00CC92')
      .enabled(!this.busy)
      .onClick(() => {
        this.onRun();
      })
    }
    .width('100%')
    .height(88)
    .padding({ left: 14, right: 12, top: 10, bottom: 10 })
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .border({ width: 1, color: '#E2E8F0' })
  }
}
