"""設定の更新要求の形。型・長さ・制御文字だけを確かめる。"""
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field

Text = Annotated[str, Field(min_length=1, max_length=200, pattern=r"^[^\x00-\x1f\x7f]+$")]
RouteName = Annotated[str, Field(pattern=r"^[a-z0-9-]{1,40}$")]


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid")


class General(Strict):
    notice: Text | None = None
    usual_model: Literal["demo-small", "demo-large"] | None = None


class Handler(Strict):
    name: RouteName
    handler: Text
    destination: Text


class Branding(Strict):
    logo_file: Text | None = None


class SettingsPatch(Strict):
    general: General = General()
    environment: dict[Text, Text] = Field(default_factory=dict, max_length=20)
    handlers: list[Handler] = Field(default_factory=list, max_length=10)
    branding: Branding = Branding()

    def rows(self) -> list[tuple[str, str, object]]:
        """保存する行（区分・名前・値）に並べる。"""
        out = [("general", k, v) for k, v in self.general.model_dump(exclude_none=True).items()]
        out += [("environment", k, v) for k, v in self.environment.items()]
        out += [("handlers", h.name, {"handler": h.handler, "destination": h.destination}) for h in self.handlers]
        out += [("branding", k, v) for k, v in self.branding.model_dump(exclude_none=True).items()]
        return out


class RelayIn(Strict):
    text: Text


class LoginIn(Strict):
    name: str = Field(max_length=200)
    password: str = Field(max_length=200)
