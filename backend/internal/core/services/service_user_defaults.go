package services

import (
	"context"

	"github.com/google/uuid"
	"github.com/sysadminsmedia/homebox/backend/internal/data/repo"
)

const defaultLocationGarage = "车库"

// ensureDefaultEntityTypes guarantees a freshly created group has the two
// baseline entity types ("global.item" and "global.location"). The frontend
// create dialogs require selecting an existing type, so without these a
// brand-new group can't create items or locations at all. GetDefault creates
// each type if missing.
func ensureDefaultEntityTypes(ctx context.Context, repos *repo.AllRepos, gid uuid.UUID) error {
	for _, isLocation := range []bool{false, true} {
		if _, err := repos.EntityTypes.GetDefault(ctx, gid, isLocation); err != nil {
			return err
		}
	}
	return nil
}

// 注册时写入数据库的默认位置/标签。fork 面向中文部署，直接使用中文名；
// 上游此处为英文，同步上游时注意本文件的取舍。
func defaultLocations() []repo.EntityCreate {
	return []repo.EntityCreate{
		{
			Name: "客厅",
		},
		{
			Name: defaultLocationGarage,
		},
		{
			Name: "厨房",
		},
		{
			Name: "卧室",
		},
		{
			Name: "卫浴",
		},
		{
			Name: "书房",
		},
		{
			Name: "阁楼",
		},
		{
			Name: "地下室",
		},
	}
}

func defaultTags() []repo.TagCreate {
	return []repo.TagCreate{
		{
			Name: "家电",
		},
		{
			Name: "智能设备",
		},
		{
			Name: "电子产品",
		},
		{
			Name: "服务器",
		},
		{
			Name: "通用",
		},
		{
			Name: "重要",
		},
	}
}
