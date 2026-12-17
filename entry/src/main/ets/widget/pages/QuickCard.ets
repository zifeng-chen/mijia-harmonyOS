// Service card UI: shows cached online summary + up to 4 quick power devices.
// Messages are sent to QuickCardAbility (refresh / toggle); router opens the quick control page.
let storage = new LocalStorage();

@Entry(storage)
@Component
struct QuickCard {
  @LocalStorageProp('updated') updated: string = '';
  @LocalStorageProp('onlineText') onlineText: string = '';
  @LocalStorageProp('count') count: number = 0;
  @LocalStorageProp('message') message: string = '';
  @LocalStorageProp('hasMessage') hasMessage: boolean = false;

  @LocalStorageProp('name1') name1: string = '';
  @LocalStorageProp('state1') state1: string = '';
  @LocalStorageProp('did1') did1: string = '';
  @LocalStorageProp('on1') on1: boolean = false;
  @LocalStorageProp('can1') can1: boolean = false;

  @LocalStorageProp('name2') name2: string = '';
  @LocalStorageProp('state2') state2: string = '';
  @LocalStorageProp('did2') did2: string = '';
  @LocalStorageProp('on2') on2: boolean = false;
  @LocalStorageProp('can2') can2: boolean = false;

  @LocalStorageProp('name3') name3: string = '';
  @LocalStorageProp('state3') state3: string = '';
  @LocalStorageProp('did3') did3: string = '';
  @LocalStorageProp('on3') on3: boolean = false;
  @LocalStorageProp('can3') can3: boolean = false;

  @LocalStorageProp('name4') name4: string = '';
  @LocalStorageProp('state4') state4: string = '';
  @LocalStorageProp('did4') did4: string = '';
  @LocalStorageProp('on4') on4: boolean = false;
  @LocalStorageProp('can4') can4: boolean = false;

  @Builder
  deviceRow(name: string, state: string, did: string, isOn: boolean, canPower: boolean) {
    Row() {
      Column() {
        Text(name)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#0F172A')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(state)
          .fontSize(10)
          .fontColor(isOn ? '#00A870' : '#64748B')
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        postCardAction(this, {
          action: 'router',
          abilityName: 'EntryAbility',
          params: { page: 'quick' },
        });
      })

      if (canPower) {
        Text(isOn ? '关' : '开')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(isOn ? '#FFFFFF' : '#334155')
          .backgroundColor(isOn ? '#00CC92' : '#E2E8F0')
          .width(36)
          .height(36)
          .textAlign(TextAlign.Center)
          .borderRadius(18)
          .onClick(() => {
            postCardAction(this, {
              action: 'message',
              params: { action: 'toggle', did: did },
            });
          })
      }
    }
    .width('100%')
    .height(54)
    .padding({ left: 12, right: 12 })
    .margin({ top: 6 })
    .backgroundColor('#FFFFFF')
    .borderRadius(12)
  }

  build() {
    Column() {
      Row() {
        Column() {
          Text('米家助手')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor('#0F172A')
          Text(this.onlineText.length > 0 ? this.onlineText : '尚未同步')
            .fontSize(11)
            .fontColor('#64748B')
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .onClick(() => {
          postCardAction(this, {
            action: 'router',
            abilityName: 'EntryAbility',
            params: { page: 'quick' },
          });
        })

        Text('刷新')
          .fontSize(11)
          .fontColor('#0F172A')
          .backgroundColor('#E2E8F0')
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(10)
          .onClick(() => {
            postCardAction(this, {
              action: 'message',
              params: { action: 'refresh' },
            });
          })
      }
      .width('100%')
      .padding({ left: 2, right: 2, top: 2, bottom: 2 })

      if (this.name1.length > 0) {
        this.deviceRow(this.name1, this.state1, this.did1, this.on1, this.can1)
      }
      if (this.name2.length > 0) {
        this.deviceRow(this.name2, this.state2, this.did2, this.on2, this.can2)
      }
      if (this.name3.length > 0) {
        this.deviceRow(this.name3, this.state3, this.did3, this.on3, this.can3)
      }
      if (this.name4.length > 0) {
        this.deviceRow(this.name4, this.state4, this.did4, this.on4, this.can4)
      }

      if (this.name1.length === 0) {
        Text('打开应用完成登录与同步后，这里会显示常用设备')
          .fontSize(12)
          .fontColor('#64748B')
          .width('100%')
          .textAlign(TextAlign.Center)
          .margin({ top: 24 })
      }

      if (this.hasMessage && this.message.length > 0) {
        Text(this.message)
          .fontSize(10)
          .fontColor('#B45309')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 4, left: 2 })
      }

      Blank()
      Text(this.updated.length > 0 ? this.updated : '点击打开快捷控制')
        .fontSize(10)
        .fontColor('#94A3B8')
        .width('100%')
        .textAlign(TextAlign.End)
        .onClick(() => {
          postCardAction(this, {
            action: 'router',
            abilityName: 'EntryAbility',
            params: { page: 'quick' },
          });
        })
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .backgroundColor('#EEF2F6')
  }
}
